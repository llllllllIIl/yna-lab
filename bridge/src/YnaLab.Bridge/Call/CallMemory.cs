using System.Globalization;
using System.Text;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Call;

/// <summary>An appointment as the phone tells it. Times are those of the phone.</summary>
public sealed record AgendaEvent(string Id, string Title, DateTime Start, DateTime End, bool Priority = false, bool Done = false, string Notes = "");

/// <summary>Weekdays: 1 = Sunday … 7 = Saturday, empty = once.</summary>
public sealed record AlarmClock(string Id, int Hour, int Minute, IReadOnlyList<int> Weekdays, string Label, bool Enabled);

/// <summary>What was seen during a call and can be named later: the chats of the last list, the appointments, the alarms, the chat on the phone.</summary>
public sealed class CallMemory(IChatCatalog chats, TimeProvider time)
{
    private const int ChatsToLookIn = 400;
    private static readonly HashSet<string> OnThePhone = ["aperta", "questa", "corrente", "attuale", "quella aperta", "questa chat", "la chat aperta", "chat aperta", "open", "current"];

    private readonly Lock _lock = new();
    private readonly Dictionary<string, AgendaEvent> _events = [];
    private readonly Dictionary<string, AlarmClock> _alarms = [];
    private IReadOnlyList<string> _numbered = [];
    private string? _openChat;
    private TimeSpan? _offset;

    /// <summary>Id of the chat that the user has on the phone's screen.</summary>
    public string? OpenChat
    {
        get { lock (_lock) return _openChat; }
        set { lock (_lock) _openChat = value; }
    }

    /// <summary>The time where the phone is.</summary>
    public DateTimeOffset Now
    {
        get { lock (_lock) return _offset is { } o ? time.GetUtcNow().ToOffset(o) : time.GetLocalNow(); }
    }

    public DateOnly Today => DateOnly.FromDateTime(Now.DateTime);

    public void PhoneTime(DateTimeOffset now)
    {
        lock (_lock) _offset = now.Offset;
    }

    public void Remember(AgendaEvent e)
    {
        lock (_lock) _events[e.Id] = e;
    }

    public void Remember(AlarmClock a)
    {
        lock (_lock) _alarms[a.Id] = a;
    }

    public AgendaEvent? Event(string? id)
    {
        lock (_lock) return id is null ? null : _events.GetValueOrDefault(id);
    }

    public AlarmClock? Alarm(string? id)
    {
        lock (_lock) return id is null ? null : _alarms.GetValueOrDefault(id);
    }

    /// <summary>The chats just listed can be called by their number, from 1.</summary>
    public void Number(IReadOnlyList<ChatInfo> listed)
    {
        lock (_lock) _numbered = listed.Select(c => c.Id).ToList();
    }

    /// <summary>
    /// The chats that a name can mean: an id, a number of the last list, "aperta" (the one on the phone) or a title,
    /// also incomplete. More than one: the user has to say which.
    /// </summary>
    public IReadOnlyList<ChatInfo> FindChat(string? name)
    {
        var wanted = Simple(name ?? "");
        if (wanted.Length == 0) return [];
        if (chats.Find(name!.Trim()) is { } exact) return [exact];

        string? known = null;
        lock (_lock)
        {
            if (OnThePhone.Contains(wanted)) known = _openChat;
            else if (int.TryParse(wanted.Split(' ')[^1], NumberStyles.None, CultureInfo.InvariantCulture, out var n)
                && wanted.Split(' ') is { Length: 1 } or ["numero" or "chat", _] && n >= 1 && n <= _numbered.Count) known = _numbered[n - 1];
        }
        if (known is not null) return chats.Find(known) is { } found ? [found] : [];

        var all = chats.List(null, ChatsToLookIn);
        IReadOnlyList<ChatInfo> Where(Func<string, bool> match) => all.Where(c => match(Simple(c.Title))).ToList();
        if (Where(t => t == wanted) is { Count: > 0 } same) return same;
        if (Where(t => t.Contains(wanted, StringComparison.Ordinal)) is { Count: > 0 } containing) return containing;
        var words = wanted.Split(' ');
        return Where(t => words.All(w => t.Contains(w, StringComparison.Ordinal)));
    }

    /// <summary>Lowercase, without accents and punctuation.</summary>
    private static string Simple(string s)
    {
        var sb = new StringBuilder(s.Length);
        foreach (var c in s.Normalize(NormalizationForm.FormD))
        {
            if (CharUnicodeInfo.GetUnicodeCategory(c) == UnicodeCategory.NonSpacingMark) continue;
            if (char.IsLetterOrDigit(c)) sb.Append(char.ToLowerInvariant(c));
            else if (sb.Length > 0 && sb[^1] != ' ') sb.Append(' ');
        }
        return sb.ToString().TrimEnd();
    }
}
