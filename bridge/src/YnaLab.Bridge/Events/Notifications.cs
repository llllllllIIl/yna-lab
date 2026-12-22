using YnaLab.Bridge.Common;

namespace YnaLab.Bridge.Events;

/// <summary>What was already taken into account of a chat: its last finished turn and its last open question or approval.</summary>
internal sealed record SeenMark(string? End, string? Request);

/// <summary>
/// The notifications and the chats still to read, on disk. Every change is told to the phones, except the ones made silently.
/// </summary>
internal sealed class Notifications(BridgeOptions options, IEventBus bus, TimeProvider time, ILogger<Notifications> log)
{
    private const int Version = 1, Kept = 200;
    private static readonly TimeSpan KeptFor = TimeSpan.FromDays(14);

    /// <summary>PersonId: the user's last message when it was born. Request: the question or approval it is about.</summary>
    internal sealed record Item(Notification Notification, string? PersonId, string? Request);

    internal sealed class Saved
    {
        public int Version { get; init; }
        public List<Item> Items { get; init; } = [];

        /// <summary>Chat id → the user's last message when it became unread.</summary>
        public Dictionary<string, string?> Unread { get; init; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, SeenMark> Seen { get; init; } = new(StringComparer.OrdinalIgnoreCase);
    }

    private readonly string _path = Path.Combine(options.DataDir, "notifications.json");
    private readonly Lock _lock = new();
    private Saved? _saved;

    /// <summary>True until the chats already on the PC have been marked as seen.</summary>
    public bool IsFirstStart
    {
        get { lock (_lock) return Load().Version == 0; }
    }

    public int Unread
    {
        get { lock (_lock) return CountUnread(); }
    }

    public bool IsUnread(string chatId)
    {
        lock (_lock) return Load().Unread.ContainsKey(chatId);
    }

    public IReadOnlyList<Notification> List(int limit)
    {
        lock (_lock) return [.. Load().Items.Select(i => i.Notification).Reverse().Take(limit)];
    }

    public SeenMark SeenOf(string chatId)
    {
        lock (_lock) return Load().Seen.GetValueOrDefault(chatId) ?? new SeenMark(null, null);
    }

    /// <summary>Everything that is on the PC when YNA Lab starts for the first time is old news.</summary>
    public void Start(IReadOnlyDictionary<string, SeenMark> marks)
    {
        lock (_lock)
        {
            _saved = new Saved { Version = Version, Seen = new(marks, StringComparer.OrdinalIgnoreCase) };
            Save();
        }
    }

    public void See(string chatId, SeenMark mark)
    {
        lock (_lock)
        {
            if (Load().Seen.GetValueOrDefault(chatId) == mark) return;
            Load().Seen[chatId] = mark;
            Save();
        }
    }

    public void MarkUnread(string chatId, string? personId)
    {
        lock (_lock)
        {
            Load().Unread[chatId] = personId;
            Save();
        }
    }

    /// <summary>One that is born already read goes in the list without telling the phones.</summary>
    public void Add(Notification notification, string? personId, string? request)
    {
        lock (_lock)
        {
            var saved = Load();
            if (saved.Items.Exists(i => i.Notification.Id == notification.Id)) return;
            saved.Items.Add(new Item(notification, personId, request));
            saved.Items.RemoveAll(i => time.GetUtcNow() - i.Notification.At > KeptFor);
            if (saved.Items.Count > Kept) saved.Items.RemoveRange(0, saved.Items.Count - Kept);
            Save();
            if (!notification.Read) bus.Publish(new { type = "notification", notification, unread = CountUnread() });
        }
    }

    /// <summary>
    /// The user wrote in the chat, or its question was answered: what was still to read about it is over.
    /// </summary>
    public void Withdraw(string chatId, string? personId, string? request)
    {
        lock (_lock)
        {
            var saved = Load();
            var over = saved.Items.Where(i => !i.Notification.Read && IsOf(i, chatId) && (i.PersonId != personId || (i.Request is not null && i.Request != request))).ToList();
            var isOldNews = saved.Unread.TryGetValue(chatId, out var writtenBefore) && writtenBefore != personId;
            if (over.Count == 0 && !isOldNews) return;
            Remove(saved, over);
            if (isOldNews || (over.Count > 0 && !saved.Items.Exists(i => !i.Notification.Read && IsOf(i, chatId)))) saved.Unread.Remove(chatId);
            Save();
        }
    }

    /// <summary>Forgets the chats that were deleted.</summary>
    public void KeepOnly(IReadOnlySet<string> chatIds)
    {
        lock (_lock)
        {
            var saved = Load();
            var gone = saved.Seen.Keys.Concat(saved.Unread.Keys).Where(id => !chatIds.Contains(id)).Distinct().ToList();
            if (gone.Count == 0) return;
            foreach (var id in gone)
            {
                saved.Seen.Remove(id);
                saved.Unread.Remove(id);
                Remove(saved, [.. saved.Items.Where(i => !i.Notification.Read && IsOf(i, id))]);
            }
            Save();
        }
    }

    /// <summary>Null reads all of them.</summary>
    public void Read(IReadOnlyCollection<string>? ids) => Read(i => ids is null || ids.Contains(i.Notification.Id), everyChat: ids is null);

    public void ReadChat(string chatId)
    {
        lock (_lock)
        {
            if (Load().Unread.Remove(chatId)) Save();
            Read(i => IsOf(i, chatId), everyChat: false);
        }
    }

    private void Read(Func<Item, bool> which, bool everyChat)
    {
        lock (_lock)
        {
            var saved = Load();
            List<string> read = [];
            HashSet<string> chats = [];
            for (var i = 0; i < saved.Items.Count; i++)
            {
                var item = saved.Items[i];
                if (item.Notification.Read || !which(item)) continue;
                saved.Items[i] = item with { Notification = item.Notification with { Read = true } };
                read.Add(item.Notification.Id);
                chats.Add(item.Notification.Chat.Id);
            }
            chats.ExceptWith(saved.Items.Where(i => !i.Notification.Read).Select(i => i.Notification.Chat.Id));
            var cleared = everyChat ? saved.Unread.Count : 0;
            if (everyChat) saved.Unread.Clear();
            foreach (var chat in chats) saved.Unread.Remove(chat);
            if (read.Count == 0 && cleared == 0) return;
            Save();
            if (read.Count > 0) bus.Publish(new { type = "read", ids = read, unread = CountUnread() });
        }
    }

    private void Remove(Saved saved, List<Item> items)
    {
        foreach (var item in items)
        {
            saved.Items.Remove(item);
            bus.Publish(new { type = "notification_withdrawn", id = item.Notification.Id, unread = CountUnread() });
        }
    }

    private static bool IsOf(Item item, string chatId) => string.Equals(item.Notification.Chat.Id, chatId, StringComparison.OrdinalIgnoreCase);

    private int CountUnread() => Load().Items.Count(i => !i.Notification.Read);

    private Saved Load() => _saved ??= SavedJson.Read<Saved>(_path, log) is { Version: Version } saved ? saved : new Saved();

    private void Save() => SavedJson.Write(_path, _saved, log);
}
