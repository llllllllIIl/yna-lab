using YnaLab.Bridge.Events;

namespace YnaLab.Bridge.Chats;

/// <summary>What the rules for the notifications need to know of a turn.</summary>
internal sealed record TurnView(long Offset, DateTimeOffset StartedAt, TurnEnd? End, IReadOnlyList<ChatImage> Shown, string Closing);

/// <summary>A chat as it is at one moment.</summary>
internal sealed record ChatSnapshot(ChatInfo Info, bool IsLive, string? LastPersonId, TurnView? Turn);

/// <summary>Puts together what was read of the chats and which of them are open.</summary>
internal sealed class ChatCatalog(
    ChatIndex index,
    LiveSessions live,
    IOwnSessions own,
    ReplyLog replies,
    ChatRuns runs,
    ChatPictures pictures,
    Notifications notifications,
    BridgeOptions options) : IChatCatalog
{
    private const int MostChats = 100, MostMessages = 200, PreviewLength = 240, Thumbnails = 4, HitsPerChat = 3;
    private static readonly string Home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);

    public IReadOnlyList<ChatInfo> List(string? query = null, int limit = 40, DateTimeOffset? before = null)
    {
        limit = Math.Clamp(limit, 1, MostChats);
        var words = WordsOf(query);
        List<ChatInfo> open = [], closed = [];
        foreach (var chat in Mine())
        {
            var info = InfoOf(chat);
            if (info.State == ChatState.Closed)
            {
                if (before is null || Seconds(info.UpdatedAt) < Seconds(before.Value)) closed.Add(info);
            }
            else if (before is null)
            {
                open.Add(info);
            }
        }

        // The open ones are few and always on the first page, together with at least one closed: the phone asks for
        // the next page with the time of the last one.
        var found = open.OrderByDescending(c => c.UpdatedAt).Where(c => Matches(c, words)).ToList();
        var most = Math.Max(limit, found.Count + 1);
        foreach (var info in closed.OrderByDescending(c => c.UpdatedAt))
        {
            // Chats of the same second stay on the same page, or the next one would skip them.
            if (found.Count >= most && Seconds(found[^1].UpdatedAt) != Seconds(info.UpdatedAt)) break;
            if (Matches(info, words)) found.Add(info);
        }
        return found;
    }

    public ChatInfo? Find(string id) => FindMine(id) is { } chat ? InfoOf(chat) : null;

    public IReadOnlyList<ChatSnapshot> Snapshots() => [.. Mine().Select(chat =>
    {
        lock (chat.Gate)
        {
            var turn = chat.Turn is { } t ? new TurnView(t.Offset, t.StartedAt, t.End, [.. t.Shown.Select(ImageOf)], t.Closing) : null;
            return new ChatSnapshot(InfoOf(chat), IsOpen(chat.Id), chat.LastPersonId, turn);
        }
    })];

    public ChatPage? Messages(string id, int limit = 40, string? before = null)
    {
        if (FindMine(id) is not { } chat) return null;
        limit = Math.Clamp(limit, 1, MostMessages);
        List<(Entry Entry, string? Text)> page;
        bool more;
        lock (chat.Gate)
        {
            var end = chat.Entries.Count;
            if (before is not null)
            {
                end = chat.Entries.FindLastIndex(e => string.Equals(e.Id, before, StringComparison.OrdinalIgnoreCase));
                if (end < 0 && !string.Equals(chat.WaitingEntry()?.Id, before, StringComparison.OrdinalIgnoreCase)) return null;
                if (end < 0) end = chat.Entries.Count;
            }
            var waiting = before is null ? chat.WaitingEntry() : null;
            var start = Math.Max(0, end - limit + (waiting is null ? 0 : 1));
            page = Take(chat.Entries.GetRange(start, end - start));
            if (waiting is not null) page.Add((waiting, waiting.Text));
            more = start > 0;
        }
        return new ChatPage(InfoOf(chat), ToMessages(chat, page), more);
    }

    public IReadOnlyList<ChatHit> Search(string text, int limit = 8)
    {
        limit = Math.Clamp(limit, 1, 50);
        var words = WordsOf(text);
        if (words.Length == 0) return [];
        List<ChatHit> hits = [];
        foreach (var chat in Mine().OrderByDescending(c => c.UpdatedAt))
        {
            if (hits.Count >= limit && hits.TrueForAll(h => h.At >= chat.UpdatedAt)) break;
            var title = TitleOf(chat);
            var found = Hits(chat, words).Take(HitsPerChat)
                .Select(hit => new ChatHit(chat.Id, title, hit.Entry.Role, hit.Entry.At, Passage(hit.Text, words[0]))).ToList();
            if (found.Count == 0 && HasAll(title, words) && InfoOf(chat) is var info)
                found.Add(new ChatHit(chat.Id, title, Transcript.Claude, info.UpdatedAt, info.LastClaude ?? info.LastUser ?? ""));
            hits.AddRange(found);
        }
        return [.. hits.OrderByDescending(h => h.At).Take(limit)];
    }

    public IReadOnlyList<ChatPage> Between(DateTimeOffset from, DateTimeOffset to, int messagesPerChat = 6)
    {
        messagesPerChat = Math.Clamp(messagesPerChat, 1, MostMessages);
        List<ChatPage> pages = [];
        foreach (var chat in Mine())
        {
            List<(Entry, string?)> taken;
            bool more;
            lock (chat.Gate)
            {
                var inside = chat.Entries.Where(e => e.At >= from && e.At < to && e.FullLength > 0).ToList();
                more = inside.Count > messagesPerChat;
                taken = Take(inside.TakeLast(messagesPerChat));
            }
            if (taken.Count > 0) pages.Add(new ChatPage(InfoOf(chat), ToMessages(chat, taken), more));
        }
        return [.. pages.OrderBy(p => p.Messages[^1].At)];
    }

    public async Task<byte[]?> ImageAsync(string id, string image, int? width, CancellationToken ct) =>
        FindPicture(id, image) is var (chat, picture) ? await pictures.GetAsync(chat, picture, width, ct) : null;

    /// <summary>The ETag of a picture, without opening it.</summary>
    public string? ImageTag(string id, string image, int? width) =>
        FindPicture(id, image) is var (chat, picture) ? ChatPictures.TagOf(chat, picture, width) : null;

    public Transcript? FindMine(string id) => index.Find(id) is { } chat && IsMine(chat) ? chat : null;

    private string TitleOf(Transcript chat)
    {
        string title;
        lock (chat.Gate) title = chat.Title ?? "Chat senza titolo";
        return replies.IsCopy(chat.Id) ? title + " (copia)" : title;
    }

    private IEnumerable<Transcript> Mine() => index.Chats.Where(IsMine);

    /// <summary>Not the sessions of YNA Lab nor those started by programs, which the user never sees on the PC.</summary>
    private bool IsMine(Transcript chat)
    {
        lock (chat.Gate)
        {
            if (chat.Entries.Count == 0 && chat.WaitingId is null) return false;
            if (replies.IsCopy(chat.Id)) return true;
            return chat.FirstEntrypoint != "sdk-cli" && !own.Contains(chat.Id) && !IsInWorkspace(chat.Folder);
        }
    }

    private bool IsInWorkspace(string? folder) =>
        folder is not null && string.Equals(Path.TrimEndingDirectorySeparator(folder), Path.TrimEndingDirectorySeparator(options.WorkspaceDir), StringComparison.OrdinalIgnoreCase);

    /// <summary>True while a Claude is using that chat: a second one would write in the same file, and messages would get lost.</summary>
    public bool IsOpen(string id) => live.Find(id) is not null || runs.Find(id) is not null;

    private ChatInfo InfoOf(Transcript chat)
    {
        var run = runs.Find(chat.Id);
        var session = live.Find(chat.Id, run?.Pid);
        lock (chat.Gate)
        {
            var state = StateOf(chat, session, run);
            var shown = chat.Turn?.Shown ?? [];
            return new ChatInfo(
                chat.Id,
                TitleOf(chat),
                ProjectOf(chat.Folder),
                state,
                state == ChatState.Working ? chat.OpenTools.LastOrDefault()?.Activity ?? ToolReader.Thinking : null,
                SinceOf(chat, session, state),
                chat.UpdatedAt,
                LastOf(chat, Transcript.User),
                LastOf(chat, Transcript.Claude),
                shown.Count,
                [.. shown.Take(Thumbnails).Select(p => p.Id)],
                notifications.IsUnread(chat.Id),
                run is not null && session is null ? [ReplyWays.Resume] : ReplyWays.Of(state, session),
                state == ChatState.Asks ? chat.OpenQuestion : null);
        }
    }

    private static ChatState StateOf(Transcript chat, LiveSession? session, ChatRun? run)
    {
        if (session is null) return run is null ? ChatState.Closed : ChatState.Working;
        if (chat.OpenQuestion is not null && session.Status != "idle") return ChatState.Asks;
        if (session.IsWaiting) return session.WaitingFor?.Contains("input", StringComparison.OrdinalIgnoreCase) == true ? ChatState.Asks : ChatState.NeedsApproval;
        return session.IsBusy || (session.Status is null && chat.IsWorking) ? ChatState.Working : ChatState.Done;
    }

    private static DateTimeOffset SinceOf(Transcript chat, LiveSession? session, ChatState state) => state switch
    {
        ChatState.Closed => chat.UpdatedAt,
        ChatState.Working => chat.Turn is { End: null } turn ? turn.StartedAt : session?.StatusSince ?? chat.UpdatedAt,
        ChatState.Asks when chat.OpenTools.FindLast(t => t.Question is not null) is { } asked => asked.At,
        _ => session?.StatusSince ?? chat.UpdatedAt,
    };

    private static string? LastOf(Transcript chat, string role)
    {
        for (var i = chat.Entries.Count - 1; i >= 0; i--)
            if (chat.Entries[i] is { Text.Length: > 0 } entry && RoleOf(entry, entry.Text) == role) return Words.Preview(OwnNote.Strip(entry.Text), PreviewLength);
        return null;
    }

    /// <summary>What the user sent from the phone to an open chat travels as a note, but the words are the user's.</summary>
    private static string RoleOf(Entry entry, string text) => entry.Role == Transcript.Note && OwnNote.IsOwn(text) ? Transcript.User : entry.Role;

    /// <summary>The name of the folder. Claude works on a copy of a project in &lt;project&gt;\.claude\worktrees\&lt;invented name&gt;.</summary>
    private static string ProjectOf(string? folder)
    {
        if (folder is null) return "";
        var copies = folder.IndexOf(@"\.claude\worktrees\", StringComparison.OrdinalIgnoreCase);
        if (copies > 0) folder = folder[..copies];
        folder = Path.TrimEndingDirectorySeparator(folder);
        if (string.Equals(folder, Home, StringComparison.OrdinalIgnoreCase)) return "Cartella personale";
        return Path.GetFileName(folder) is { Length: > 0 } name ? name : folder;
    }

    // ---- messages

    /// <summary>The texts are taken together with their messages, because a refresh can drop them from memory a moment later.</summary>
    private static List<(Entry, string?)> Take(IEnumerable<Entry> entries) => [.. entries.Select(e => (e, e.IsWhole ? e.Text : null))];

    private static List<ChatMessage> ToMessages(Transcript chat, List<(Entry Entry, string? Text)> entries)
    {
        using var file = new TranscriptTexts(chat);
        return [.. entries.Select(e =>
        {
            var text = e.Text ?? file.Read(e.Entry);
            return new ChatMessage(e.Entry.Id, RoleOf(e.Entry, text), OwnNote.Strip(text), e.Entry.At, e.Entry.Work, ImagesOf(e.Entry));
        })];
    }

    /// <summary>What Claude shows on purpose; if it showed nothing, what it looked at.</summary>
    private static List<ChatImage> ImagesOf(Entry entry)
    {
        var isShowing = entry.Pictures.Any(p => p.Origin == PictureOrigin.Shown);
        return [.. entry.Pictures.Where(p => !isShowing || p.Origin == PictureOrigin.Shown).Select(ImageOf)];
    }

    private static ChatImage ImageOf(Picture p) =>
        new(p.Id, p.Width, p.Height, p.Origin == PictureOrigin.Seen ? "Guardata da Claude" : p.Caption);

    private (Transcript, Picture)? FindPicture(string id, string image)
    {
        if (FindMine(id) is not { } chat) return null;
        lock (chat.Gate)
        {
            var picture = chat.Waiting.Find(p => p.Id == image);
            for (var i = chat.Entries.Count - 1; picture is null && i >= 0; i--)
                picture = chat.Entries[i].Pictures.FirstOrDefault(p => p.Id == image);
            return picture is null ? null : (chat, picture);
        }
    }

    // ---- search

    private static string[] WordsOf(string? query) =>
        [.. Words.Fold(query ?? "").Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Distinct().Take(10)];

    private bool Matches(ChatInfo info, string[] words) =>
        words.Length == 0 || HasAll(info.Title, words) || (index.Find(info.Id) is { } chat && Hits(chat, words).Any());

    private static bool HasAll(string text, string[] words) => Array.TrueForAll(words, w => Words.Find(text, w) >= 0);

    /// <summary>The newest first. What is not in memory is looked for in the file, after the rest.</summary>
    private static IEnumerable<(Entry Entry, string Text)> Hits(Transcript chat, string[] words)
    {
        List<(Entry Entry, string? Text)> entries;
        lock (chat.Gate) entries = [.. chat.Entries.Where(e => e.FullLength > 0).Select(e => (e, e.Text))];
        entries.Reverse();
        List<Entry> inFile = [];
        foreach (var (entry, text) in entries)
        {
            if (text is not null && HasAll(text, words)) yield return (entry, text);
            else if (text is null || text.Length < entry.FullLength) inFile.Add(entry);
        }
        using var file = new TranscriptTexts(chat);
        foreach (var entry in inFile)
            if (file.Read(entry) is var text && HasAll(text, words)) yield return (entry, text);
    }

    private static string Passage(string text, string word)
    {
        const int around = 100;
        var at = Math.Max(0, Words.Find(text, word));
        var start = at <= around ? 0 : text.LastIndexOf(' ', at - around / 2) is var space && space > at - around ? space + 1 : at - around / 2;
        return (start > 0 ? "…" : "") + Words.Preview(text[start..], around * 2);
    }

    /// <summary>The phone knows the times without the fractions of a second.</summary>
    private static long Seconds(DateTimeOffset at) => at.ToUnixTimeSeconds();
}
