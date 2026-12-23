using System.Text.Json;
using YnaLab.Bridge.Common;
using YnaLab.Bridge.Events;

namespace YnaLab.Bridge.Chats;

/// <summary>
/// Follows the chats: reads what is new, tells the phones what changed and gives a look at the replies on their way
/// and at the notifications. Windows says when a file changes; a look every second covers what it forgets.
/// </summary>
internal sealed class ChatMonitor(
    ChatIndex index,
    LiveSessions live,
    ChatCatalog catalog,
    Deliveries deliveries,
    NotificationRules rules,
    Notifications notifications,
    IEventBus bus,
    BridgeOptions options,
    ILogger<ChatMonitor> log) : BackgroundService
{
    private static readonly TimeSpan LookEvery = TimeSpan.FromSeconds(1), Breath = TimeSpan.FromMilliseconds(250);

    private readonly SemaphoreSlim _wake = new(0, 1);
    private readonly SemaphoreSlim _looking = new(1, 1);
    private Dictionary<string, byte[]>? _told;

    /// <summary>Something changed: no need to wait for the next look.</summary>
    public void LookNow()
    {
        try { _wake.Release(); }
        catch (SemaphoreFullException) { } // already awake
    }

    public async Task TickAsync(CancellationToken ct = default)
    {
        await _looking.WaitAsync(ct);
        try
        {
            live.Refresh();
            await index.RefreshAsync(ct: ct);
            deliveries.Look();
            if (!index.IsComplete) return; // the folder of the chats could not be listed: nothing says that they are gone
            var chats = catalog.Snapshots();
            rules.Check(chats, index.Unreadable);
            TellChanges(chats);
        }
        finally
        {
            _looking.Release();
        }
    }

    protected override async Task ExecuteAsync(CancellationToken stopping)
    {
        using var chats = Watch(options.ClaudeProjectsDir, "*.jsonl");
        using var sessions = Watch(options.ClaudeSessionsDir, "*.json");
        try
        {
            while (true)
            {
                try
                {
                    await TickAsync(stopping);
                }
                catch (Exception e) when (!stopping.IsCancellationRequested)
                {
                    log.LogError(e, "The chats could not be followed");
                }
                await Task.Delay(Breath, stopping); // Claude writes many lines in a row
                await _wake.WaitAsync(LookEvery, stopping);
            }
        }
        finally
        {
            await index.SaveAsync();
        }
    }

    /// <summary>Null if the folder is not there (yet) or cannot be watched: the look every second is enough.</summary>
    private FileSystemWatcher? Watch(string folder, string filter)
    {
        try
        {
            return Directory.Exists(folder) ? Watcher(folder, filter) : null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException)
        {
            log.LogWarning("Windows does not tell when the chats change: {Reason}", e.Message);
            return null;
        }
    }

    private FileSystemWatcher Watcher(string folder, string filter)
    {
        var watcher = new FileSystemWatcher(folder, filter)
        {
            IncludeSubdirectories = true,
            NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size,
        };
        watcher.Changed += (_, _) => LookNow();
        watcher.Created += (_, _) => LookNow();
        watcher.Deleted += (_, _) => LookNow();
        watcher.Renamed += (_, _) => LookNow();
        watcher.EnableRaisingEvents = true;
        return watcher;
    }

    private void TellChanges(IReadOnlyList<ChatSnapshot> chats)
    {
        // A phone that connected during the first reading may have received only a part of the chats.
        if (_told is null && bus.Listeners > 0) bus.Publish(new { type = "reset" });
        var now = new Dictionary<string, byte[]>(chats.Count);
        foreach (var chat in chats)
        {
            var info = chat.Info with { Unread = notifications.IsUnread(chat.Info.Id) };
            // The time alone is not news: it moves with every line that Claude writes.
            var what = now[info.Id] = JsonSerializer.SerializeToUtf8Bytes(info with { UpdatedAt = default }, BridgeJson.Options);
            if (_told is not null && !(_told.TryGetValue(info.Id, out var before) && before.AsSpan().SequenceEqual(what)))
                bus.Publish(new { type = "chat", chat = info });
        }
        _told = now;
    }
}
