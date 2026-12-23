using YnaLab.Bridge.Media;

namespace YnaLab.Bridge.Events;

/// <summary>
/// The live topics of the phones: the status of the PC every two seconds, the player when something changes.
/// Nothing is read while nobody watches.
/// </summary>
internal sealed class LiveTopics : BackgroundService
{
    private static readonly TimeSpan Look = TimeSpan.FromSeconds(1), StatusEvery = TimeSpan.FromSeconds(2);

    /// <summary>A position further than this from where the song should be means that somebody moved it.</summary>
    private const int JumpMs = 2000;

    private readonly EventBus _bus;
    private readonly PcReader _pc;
    private readonly TimeProvider _time;
    private readonly ILogger<LiveTopics> _log;
    private readonly SemaphoreSlim _wake = new(0, 1);
    private volatile bool _isNewWatcher;
    private DateTimeOffset _statusAt, _playerAt;
    private PlayerState? _told;

    public LiveTopics(EventBus bus, PcReader pc, TimeProvider time, ILogger<LiveTopics> log)
    {
        (_bus, _pc, _time, _log) = (bus, pc, time, log);
        bus.WatchChanged += OnWatchChanged;
    }

    protected override async Task ExecuteAsync(CancellationToken stopping)
    {
        while (true)
        {
            await _wake.WaitAsync(_bus.Listeners > 0 ? Look : Timeout.InfiniteTimeSpan, stopping);
            await TickAsync();
        }
    }

    private void OnWatchChanged()
    {
        _isNewWatcher = true;
        try { _wake.Release(); }
        catch (SemaphoreFullException) { } // already awake
    }

    public async Task TickAsync()
    {
        var isNew = _isNewWatcher;
        _isNewWatcher = false;
        var now = _time.GetUtcNow();
        try
        {
            if (_bus.IsWatched(EventBus.Status) && (isNew || now - _statusAt >= StatusEvery) && _pc.Status() is { } status)
            {
                _statusAt = now;
                _bus.Publish(new { type = EventBus.Status, status });
            }
            if (_bus.IsWatched(EventBus.Media) && await _pc.PlayerAsync() is var player && (isNew || HasChanged(player, now)))
            {
                (_told, _playerAt) = (player, now);
                _bus.Publish(new { type = EventBus.Media, media = player.Media, volume = player.Volume });
            }
        }
        catch (Exception e)
        {
            _log.LogWarning(e, "The state of the PC could not be read");
        }
    }

    private bool HasChanged(PlayerState player, DateTimeOffset now)
    {
        if (_told is not { } told || player.Volume != told.Volume) return true;
        if (player.Media is not { } media || told.Media is not { } before) return player.Media != told.Media;
        if (media with { PositionMs = 0 } != before with { PositionMs = 0 }) return true;
        var expected = before.PositionMs + (before.IsPlaying ? (long)(now - _playerAt).TotalMilliseconds : 0);
        return Math.Abs(media.PositionMs - expected) > JumpMs;
    }
}
