using System.Text.Json.Serialization;

namespace YnaLab.Bridge.Chats;

internal enum PictureOrigin
{
    /// <summary>Attached by the user.</summary>
    Person,
    /// <summary>Shown to the user by Claude.</summary>
    Shown,
    /// <summary>Looked at by Claude while working, such as a screenshot.</summary>
    Seen,
}

/// <summary>Either a file (Path) or a stretch of base64 inside the session file (Offset and Length).</summary>
internal sealed record Picture(string Id, PictureOrigin Origin, int Width, int Height, string? Caption, string? Path, long Offset, int Length);

/// <summary>One message. The text stays here only for the newest ones, and shortened: the rest is read from the file when needed.</summary>
internal sealed class Entry
{
    public required string Id { get; init; }
    public required string Role { get; init; }
    public DateTimeOffset At { get; init; }
    public long Offset { get; init; }
    public int Length { get; init; }
    public string? Text { get; set; }
    public int FullLength { get; init; }
    public string? NoteId { get; init; }
    public IReadOnlyList<Picture> Pictures { get; init; } = [];
    public ChatWork? Work { get; set; }

    [JsonIgnore] public bool IsWhole => Text is not null && Text.Length == FullLength;
}

internal enum TurnOutcome { Done, Interrupted, Failed }

internal sealed record TurnEnd(string Id, DateTimeOffset At, long Offset, TurnOutcome Outcome, string? Error);

/// <summary>From a message that makes Claude work to the end of its answer.</summary>
internal sealed class Turn
{
    public long Offset { get; init; }
    public DateTimeOffset StartedAt { get; init; }
    public int Tools { get; set; }
    public List<Picture> Shown { get; init; } = [];
    public string? ReplyId { get; set; }

    /// <summary>The last words of Claude's last message: a question is asked there.</summary>
    public string Closing { get; set; } = "";
    public TurnEnd? End { get; set; }
}

internal sealed record OpenTool(string Id, string Activity, DateTimeOffset At, ChatQuestion? Question);

internal sealed record QueuedText(long Offset, string Text);

/// <summary>
/// What the bridge remembers of one session file, built by adding its records in order. It is saved as JSON,
/// so that after a restart only the new part of the file is read. Everything is read and changed under <see cref="Gate"/>.
/// </summary>
internal sealed class Transcript
{
    public const string User = "user", Claude = "claude", Note = "note";
    public const int TextsKept = 300, TextKept = 4000;
    private const int TitleLength = 80, ClosingKept = 400, SeenPicturesPerMessage = 6, QueueKept = 8;
    public static readonly TimeSpan LongTurn = TimeSpan.FromSeconds(20);

    [JsonIgnore] public Lock Gate { get; } = new();

    public required string Id { get; init; }
    public required string Path { get; init; }

    /// <summary>Which file was read, and how far (always just after a complete line).</summary>
    public DateTime CreatedUtc { get; set; }
    public DateTime WrittenUtc { get; set; }
    public long Offset { get; set; }

    /// <summary>The last bytes read, to notice a file that was rewritten.</summary>
    public byte[] Tail { get; set; } = [];

    /// <summary>The size of the file at the last look: more than Offset while its last line is being written.</summary>
    [JsonIgnore] public long SeenLength { get; set; } = -1;

    public string? CustomTitle { get; set; }
    public string? AgentName { get; set; }
    public string? AiTitle { get; set; }

    /// <summary>How the chat begins: its title until Claude finds one.</summary>
    public string? FirstWords { get; set; }
    public string? Folder { get; set; }
    public string? FirstEntrypoint { get; set; }
    public string? PermissionMode { get; set; }
    public DateTimeOffset UpdatedAt { get; set; }

    public List<Entry> Entries { get; init; } = [];
    public string? LastPersonId { get; set; }
    public Turn? Turn { get; set; }
    public TurnEnd? LastEnd { get; set; }
    public long LastClaudeOffset { get; set; } = -1;
    public List<OpenTool> OpenTools { get; init; } = [];

    /// <summary>The last texts that entered the queue of the chat, to know that a reply arrived even before Claude reads it.</summary>
    public List<QueuedText> Queue { get; init; } = [];

    /// <summary>Pictures already shown or seen that wait for Claude's next message, where they will appear.</summary>
    public List<Picture> Waiting { get; init; } = [];
    public string? WaitingId { get; set; }
    public DateTimeOffset WaitingAt { get; set; }
    public int NextPicture { get; set; } = 1;

    public int UnknownRecords { get; set; }
    public int UnreadableLines { get; set; }

    [JsonIgnore] public string? Title => CustomTitle ?? AgentName ?? AiTitle ?? FirstWords;
    [JsonIgnore] public bool IsWorking => Turn is { End: null };
    [JsonIgnore] public ChatQuestion? OpenQuestion => OpenTools.FindLast(t => t.Question is not null)?.Question;

    public void Add(SessionRecord record)
    {
        switch (record.Kind)
        {
            case RecordKind.Unknown: UnknownRecords++; return;
            case RecordKind.Unreadable: UnreadableLines++; return;
            case RecordKind.CustomTitle: CustomTitle = record.Text; return;
            case RecordKind.AgentName: AgentName = record.Text; return;
            case RecordKind.AiTitle: AiTitle = record.Text; return;
            case RecordKind.Relocated: Folder = record.Cwd ?? Folder; return;
            case RecordKind.Enqueued:
                Queue.Add(new QueuedText(record.Offset, Words.Cut(record.Text, TextKept)));
                if (Queue.Count > QueueKept) Queue.RemoveAt(0);
                return;
        }

        if (record.Cwd is { Length: > 0 } cwd && !IsHomeOf(Folder) && (Folder is null || IsHomeOf(cwd))) Folder = cwd;
        FirstEntrypoint ??= record.Entrypoint;
        PermissionMode = record.PermissionMode ?? PermissionMode;
        if (record.Kind == RecordKind.Nothing) return;

        var at = record.At ?? UpdatedAt;
        if (at > UpdatedAt) UpdatedAt = at;
        switch (record.Kind)
        {
            case RecordKind.Person:
                Begin(record, at);
                AddEntry(record, User, at, Number(record.Pictures, PictureOrigin.Person));
                break;
            case RecordKind.Note:
                Begin(record, at);
                AddEntry(record, Note, at, []);
                break;
            case RecordKind.Trigger:
                Begin(record, at);
                break;
            case RecordKind.Claude:
                AddClaude(record, at);
                break;
            case RecordKind.ToolResults:
                OpenTools.RemoveAll(t => record.Results.Contains(t.Id));
                Wait(Number(record.Pictures, PictureOrigin.Seen), record.Id, at);
                break;
            case RecordKind.Interrupted:
                if (IsWorking) End(record, at, TurnOutcome.Interrupted);
                break;
        }
    }

    /// <summary>Claude Code keeps a chat in a folder named after the place where it started: that is the place to go back to.</summary>
    private bool IsHomeOf(string? folder)
    {
        if (folder is null) return false;
        var name = System.IO.Path.GetFileName(System.IO.Path.GetDirectoryName(Path.AsSpan()));
        if (name.Length != folder.Length) return false;
        for (var i = 0; i < name.Length; i++)
            if (name[i] != (char.IsAsciiLetterOrDigit(folder[i]) ? folder[i] : '-')) return false;
        return true;
    }

    private void Begin(SessionRecord record, DateTimeOffset at)
    {
        if (record.Queued && IsWorking) return; // it joins the turn in progress
        FlushWaiting();
        OpenTools.Clear();
        Turn = new Turn { Offset = record.Offset, StartedAt = at };
    }

    private void AddClaude(SessionRecord record, DateTimeOffset at)
    {
        LastClaudeOffset = record.Offset;
        var turn = Turn ??= new Turn { Offset = record.Offset, StartedAt = at };
        // Something (a stop hook, for instance) can make Claude go on after the end of its answer.
        if (turn.End is not null && (record.ReplyId is null || record.ReplyId != turn.ReplyId)) Reopen(turn);
        turn.ReplyId = record.ReplyId;

        foreach (var tool in record.Tools)
        {
            turn.Tools++;
            OpenTools.Add(new OpenTool(tool.Id, tool.Activity, at, tool.Question));
            var shown = Shown(tool);
            turn.Shown.AddRange(shown);
            Wait(shown, record.Id, at);
        }
        if (record.Text.Length > 0)
        {
            turn.Closing = record.Text.Length > ClosingKept ? record.Text[^ClosingKept..] : record.Text;
            var pictures = TakeWaiting();
            ForgetWork();
            AddEntry(record, Claude, at, pictures);
        }
        if (record.Error is not null) End(record, at, TurnOutcome.Failed);
        else if (record.StopReason is not (null or "tool_use" or "pause_turn")) End(record, at, TurnOutcome.Done);
    }

    private void End(SessionRecord record, DateTimeOffset at, TurnOutcome outcome)
    {
        var turn = Turn!;
        turn.End = LastEnd = new TurnEnd(record.Id, at, record.Offset, outcome, record.Error);
        OpenTools.Clear();
        var elapsed = at - turn.StartedAt;
        if (elapsed >= LongTurn && LastOfTurn() is { } last) last.Work = new ChatWork((int)elapsed.TotalSeconds, turn.Tools);
    }

    private void Reopen(Turn turn)
    {
        ForgetWork();
        turn.End = null;
    }

    private void ForgetWork()
    {
        if (Turn?.End is not null && LastOfTurn() is { } last) last.Work = null;
    }

    private Entry? LastOfTurn() =>
        Entries.Count > 0 && Entries[^1] is { Role: Claude } last && last.Offset >= Turn!.Offset ? last : null;

    private void AddEntry(SessionRecord record, string role, DateTimeOffset at, IReadOnlyList<Picture> pictures)
    {
        if (record.Text.Length > 0 && (FirstWords is null || (role == User && LastPersonId is null))) FirstWords = Words.Preview(record.Text, TitleLength);
        if (role == User || OwnNote.IsOwn(record.Text)) LastPersonId = record.Id;
        Entries.Add(new Entry
        {
            Id = record.Id,
            Role = role,
            At = at,
            Offset = record.Offset,
            Length = record.Length,
            Text = Words.Cut(record.Text, TextKept),
            FullLength = record.Text.Length,
            NoteId = record.NoteId,
            Pictures = pictures,
        });
        for (var i = Entries.Count - TextsKept - 1; i >= 0 && Entries[i].Text is { Length: > 0 }; i--) Entries[i].Text = null;
    }

    // ---- pictures

    /// <summary>Every picture of the file gets the next number, usable or not: so the numbers stay the same if the file is read again.</summary>
    private List<Picture> Number(List<InlinePicture> inline, PictureOrigin origin)
    {
        List<Picture> pictures = [];
        foreach (var (offset, length, size) in inline)
        {
            var id = $"{NextPicture++}";
            if (size.IsKnown) pictures.Add(new Picture(id, origin, size.Width, size.Height, null, null, offset, length));
        }
        return pictures;
    }

    private List<Picture> Shown(ToolUse tool)
    {
        List<Picture> pictures = [];
        foreach (var file in tool.Files)
        {
            if (!PictureFiles.IsPicture(System.IO.Path.GetExtension(file))) continue;
            var id = $"{NextPicture++}";
            if (PictureFiles.Resolve(file, Folder) is not { } path || PictureFiles.Measure(path) is not { IsKnown: true } size) continue;
            pictures.Add(new Picture(id, PictureOrigin.Shown, size.Width, size.Height, tool.Caption, path, 0, 0));
        }
        return pictures;
    }

    private void Wait(List<Picture> pictures, string id, DateTimeOffset at)
    {
        if (pictures.Count == 0) return;
        Waiting.AddRange(pictures);
        if (pictures[0].Origin == PictureOrigin.Shown || WaitingId is null) (WaitingId, WaitingAt) = (id, at);
        while (Waiting.Count(p => p.Origin == PictureOrigin.Seen) > SeenPicturesPerMessage)
            Waiting.Remove(Waiting.First(p => p.Origin == PictureOrigin.Seen));
    }

    private Picture[] TakeWaiting()
    {
        Picture[] pictures = [.. Waiting.OrderBy(p => p.Origin)];
        Waiting.Clear();
        WaitingId = null;
        return pictures;
    }

    /// <summary>Pictures shown without a word after them become a message of their own.</summary>
    public Entry? WaitingEntry() => Waiting.Exists(p => p.Origin == PictureOrigin.Shown)
        ? new Entry { Id = WaitingId!, Role = Claude, At = WaitingAt, Text = "", Pictures = [.. Waiting.OrderBy(p => p.Origin)] }
        : null;

    private void FlushWaiting()
    {
        if (WaitingEntry() is { } entry) Entries.Add(entry);
        TakeWaiting();
    }
}
