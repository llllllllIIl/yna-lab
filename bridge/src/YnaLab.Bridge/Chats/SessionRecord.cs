namespace YnaLab.Bridge.Chats;

internal enum RecordKind
{
    /// <summary>A record we know and do not need.</summary>
    Nothing,
    /// <summary>A record this version has never heard of.</summary>
    Unknown,
    /// <summary>Not JSON at all.</summary>
    Unreadable,
    /// <summary>The user's own words.</summary>
    Person,
    /// <summary>A message from another chat.</summary>
    Note,
    /// <summary>A message or a note that reached a busy chat and waits for its turn.</summary>
    Enqueued,
    /// <summary>Something else that makes Claude work: a finished background task, a sub-agent's report.</summary>
    Trigger,
    Claude,
    ToolResults,
    Interrupted,
    CustomTitle,
    AgentName,
    AiTitle,
    Relocated,
}

internal sealed record ToolUse(string Id, string Name, string Activity, ChatQuestion? Question, IReadOnlyList<string> Files, string? Caption);

/// <summary>What one line of a session file says, reduced to what the bridge uses.</summary>
internal sealed class SessionRecord
{
    public RecordKind Kind { get; set; }
    public long Offset { get; init; }
    public int Length { get; init; }
    public string Id { get; set; } = "";
    public DateTimeOffset? At { get; set; }
    public string? Cwd { get; set; }
    public string? Entrypoint { get; set; }
    public string? PermissionMode { get; set; }

    /// <summary>The message, already cleaned; the title for the title records.</summary>
    public string Text { get; set; } = "";

    /// <summary>Written while Claude was working: it belongs to the turn in progress.</summary>
    public bool Queued { get; set; }

    /// <summary>The id that SendMessage gave to a note.</summary>
    public string? NoteId { get; set; }

    /// <summary>One answer of Claude is written as several records with the same reply id.</summary>
    public string? ReplyId { get; set; }

    public string? Model { get; set; }
    public string? StopReason { get; set; }
    public string? Error { get; set; }
    public List<ToolUse> Tools { get; } = [];
    public List<string> Results { get; } = [];
    public List<InlinePicture> Pictures { get; } = [];
}

/// <summary>A picture written inside the session file as base64.</summary>
internal readonly record struct InlinePicture(long Offset, int Length, PictureSize Size);
