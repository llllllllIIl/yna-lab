using System.Threading.Channels;

namespace YnaLab.Bridge.Media;

/// <summary>
/// Keeps in memory what is playing. One loop reads Windows when an event says that something changed, and every few
/// seconds in case an event got lost; everybody else reads the result, which costs nothing.
/// </summary>
public sealed class MediaMonitor : IMediaController, IDisposable
{
    public static readonly TimeSpan PollInterval = TimeSpan.FromSeconds(5);
    public static readonly TimeSpan ReadTimeout = TimeSpan.FromSeconds(4);

    /// <summary>How long a new song can keep us waiting for its own cover.</summary>
    public static readonly TimeSpan ArtworkDelay = TimeSpan.FromSeconds(2);

    private static readonly TimeSpan TimerSlack = TimeSpan.FromMilliseconds(100);
    private const int ArtworksKept = 4;

    /// <summary>One answer of Windows. Track is null when it was not asked for.</summary>
    private sealed record Reading(IMediaSession Session, PlaybackReading Playback, TimelineReading Timeline, TrackReading? Track, Artwork? Picture);

    /// <summary>The player on show. OldPicture is not believed as its cover until CoverDeadline.</summary>
    private sealed record Shown(
        IMediaSession Session, PlaybackReading Playback, TrackReading Track, Artwork? Picture, string? OldPicture, DateTimeOffset? CoverDeadline)
    {
        public bool IsWaitingForCover => CoverDeadline is not null;
        public Artwork? Cover => IsWaitingForCover ? null : Picture;
    }

    /// <summary>The player paused from the phone, and who else was playing then: it stays on show until something new starts.</summary>
    private sealed record Hold(string AppId, IReadOnlyList<string> Others);

    private readonly IMediaSessions _windows;
    private readonly TimeProvider _time;
    private readonly ILogger _log;
    private readonly Lazy<Task> _firstReading;
    private readonly Channel<bool> _wake = Channel.CreateBounded<bool>(new BoundedChannelOptions(1) { FullMode = BoundedChannelFullMode.DropWrite });
    private int _dirty;
    private int _failures;
    private ITimer? _poll;

    private readonly Lock _lock = new(); // guards what follows; never held while Windows is asked
    private readonly PlaybackClock _clock = new();
    private readonly List<Artwork> _artworks = []; // newest last
    private TaskCompletionSource _nextChange = NewSignal();
    private Shown? _shown;
    private IReadOnlyList<string> _playing = [];
    private string? _lastPlaying;
    private Hold? _hold;
    private ITimer? _coverTimer;

    public MediaMonitor(IMediaSessions windows, TimeProvider time, ILogger<MediaMonitor> log)
    {
        (_windows, _time, _log) = (windows, time, log);
        _firstReading = new Lazy<Task>(Start);
    }

    public event Action? Changed;

    public async Task<MediaState?> GetAsync()
    {
        await _firstReading.Value;
        lock (_lock)
        {
            if (_shown is not { } shown) return null;
            var (track, playback) = (shown.Track, shown.Playback);
            return new MediaState(
                track.Title, track.Artist, track.Album,
                (long)_clock.Duration.TotalMilliseconds, (long)_clock.Position(_time.GetUtcNow()).TotalMilliseconds,
                playback.IsPlaying, playback.Shuffle, playback.Repeat, shown.Session.AppId,
                shown.IsWaitingForCover || shown.Cover is not null,
                AdDetector.IsAd(track.Title, track.Artist, shown.Session.AppId),
                shown.Cover?.Id, playback.CanSeek, playback.CanNext, playback.CanPrevious, playback.CanShuffle, playback.CanRepeat);
        }
    }

    public async Task<Artwork?> GetArtworkAsync(string? id)
    {
        await _firstReading.Value;
        while (true)
        {
            Task change;
            lock (_lock)
            {
                if (id is not null) return _artworks.Find(a => a.Id == id);
                if (_shown is not { IsWaitingForCover: true }) return _shown?.Cover;
                change = _nextChange.Task;
            }
            await change;
        }
    }

    public async Task CommandAsync(MediaCommand c)
    {
        await _firstReading.Value;
        Shown? shown;
        lock (_lock)
        {
            shown = _shown;
            if (shown is { Playback.IsPlaying: true } && c is MediaCommand.Pause or MediaCommand.Toggle)
                _hold = new Hold(shown!.Session.AppId, _playing);
        }
        if (shown is not null) await AskAsync(() => shown.Session.SendAsync(c));
    }

    public async Task<bool> SeekAsync(TimeSpan position)
    {
        await _firstReading.Value;
        Shown? shown;
        TimeSpan duration;
        lock (_lock) (shown, duration) = (_shown, _clock.Duration);
        if (shown is not { Playback.CanSeek: true }) return false;

        if (duration > TimeSpan.Zero && position > duration) position = duration;
        if (position < TimeSpan.Zero) position = TimeSpan.Zero;
        if (!await AskAsync(() => shown.Session.SeekAsync(position))) return false;
        lock (_lock) _clock.Seek(position, _time.GetUtcNow()); // Windows confirms a moment later
        Tell();
        return true;
    }

    public void Dispose()
    {
        _windows.Changed -= Wake;
        _poll?.Dispose();
        _wake.Writer.TryComplete();
        lock (_lock) _coverTimer?.Dispose();
    }

    private static TaskCompletionSource NewSignal() => new(TaskCreationOptions.RunContinuationsAsynchronously);

    private Task Start()
    {
        var first = NewSignal();
        _windows.Changed += Wake;
        _poll = _time.CreateTimer(_ => Wake(MediaParts.All), null, PollInterval, PollInterval);
        Wake(MediaParts.All);
        _ = Task.Run(() => FollowAsync(first));
        return first.Task;
    }

    private void Wake(MediaParts parts)
    {
        Interlocked.Or(ref _dirty, (int)parts);
        _wake.Writer.TryWrite(true);
    }

    private async Task FollowAsync(TaskCompletionSource first)
    {
        await foreach (var _ in _wake.Reader.ReadAllAsync())
        {
            var parts = (MediaParts)Interlocked.Exchange(ref _dirty, 0);
            bool changed;
            try
            {
                changed = Show(await ReadAsync(parts).WaitAsync(ReadTimeout, _time));
                _failures = 0;
            }
            catch (Exception ex)
            {
                // A player that closes while it is being read is normal; the next poll starts again from nothing.
                if (_failures++ == 0) _log.LogWarning(ex, "Windows' media controls did not answer");
                Reset();
                changed = _failures > 1 && Show(null);
            }
            if (changed) Tell();
            first.TrySetResult();
        }
    }

    private void Reset()
    {
        try
        {
            _windows.Reset();
        }
        catch (Exception ex)
        {
            _log.LogWarning(ex, "Windows' media controls could not be let go"); // nothing may end the loop above
        }
    }

    private void Tell()
    {
        try
        {
            Changed?.Invoke();
        }
        catch (Exception ex)
        {
            _log.LogError(ex, "A listener failed"); // its problem must not stop the readings
        }
    }

    /// <summary>Asks Windows. The track is asked only when needed: it is the slow part. Null when nothing is open.</summary>
    private async Task<Reading?> ReadAsync(MediaParts parts)
    {
        var players = new List<(SessionInfo Info, IMediaSession Session, PlaybackReading Playback)>();
        foreach (var session in await _windows.ListAsync())
            if (session.ReadPlayback() is { } playback) players.Add((new SessionInfo(session.AppId, playback.IsPlaying), session, playback));

        SessionInfo? pick;
        string? shownNow;
        lock (_lock)
        {
            shownNow = _shown?.Session.AppId;
            pick = Choose([.. players.Select(p => p.Info)]);
        }
        if (pick is null) return null;

        var (_, chosen, state) = players.Find(p => ReferenceEquals(p.Info, pick));
        var track = parts.HasFlag(MediaParts.Track) || chosen.AppId != shownNow ? await chosen.ReadTrackAsync() : null;
        return new Reading(chosen, state, chosen.ReadTimeline(), track, ArtworkFormat.Read(track?.Picture));
    }

    private SessionInfo? Choose(IReadOnlyList<SessionInfo> sessions)
    {
        _playing = [.. sessions.Where(s => s.IsPlaying).Select(s => s.AppId)];
        if (_hold is { } hold)
        {
            var held = sessions.FirstOrDefault(s => s.AppId == hold.AppId);
            if (held is not null && _playing.All(p => p == hold.AppId || hold.Others.Contains(p)))
            {
                _hold = hold with { Others = _playing }; // one that stops and starts again is something new
                return held;
            }
            _hold = null;
        }
        var pick = MediaSessionPicker.Pick(sessions, _lastPlaying);
        if (pick is { IsPlaying: true }) _lastPlaying = pick.AppId;
        return pick;
    }

    /// <summary>Puts a reading on show. True when somebody looking at it would notice.</summary>
    private bool Show(Reading? reading)
    {
        lock (_lock)
        {
            var before = _shown;
            var changed = before is not null;
            if (reading is null)
            {
                _shown = null;
                _clock.Forget();
            }
            else
            {
                var now = _time.GetUtcNow();
                if (before?.Session.AppId != reading.Session.AppId) before = null; // another player: nothing to compare with
                var track = reading.Track ?? before!.Track;
                var newSong = before is null || !track.IsSameSong(before.Track);
                _shown = WithCover(reading, track, before, now);
                changed = _clock.Update(reading.Timeline, reading.Playback.IsPlaying, newSong, now) || newSong
                          || _shown.Playback != before!.Playback || _shown.Cover?.Id != before.Cover?.Id
                          || _shown.IsWaitingForCover != before.IsWaitingForCover;
            }
            if (changed)
            {
                _nextChange.TrySetResult();
                _nextChange = NewSignal();
            }
            return changed;
        }
    }

    /// <summary>
    /// Players often publish the title first and the picture later. After a change of song, the picture that was
    /// there before is not believed for a moment, unless the album is the same.
    /// </summary>
    private Shown WithCover(Reading reading, TrackReading track, Shown? before, DateTimeOffset now)
    {
        var picture = reading.Track is null ? before!.Picture : reading.Picture;
        var (old, deadline) = (before?.OldPicture, before?.CoverDeadline);
        if (before is not null && !track.IsSameSong(before.Track))
        {
            old = before.Picture?.Id;
            var sameAlbum = !string.IsNullOrEmpty(track.Album) && track.Album == before.Track.Album;
            deadline = sameAlbum && picture is not null ? null : now + ArtworkDelay;
            _coverTimer?.Dispose();
            _coverTimer = _time.CreateTimer(_ => Wake(MediaParts.Track), null, ArtworkDelay, Timeout.InfiniteTimeSpan);
        }
        if ((picture is not null && picture.Id != old) || now + TimerSlack >= deadline) deadline = null;

        if (deadline is null && picture is not null && _artworks.All(a => a.Id != picture.Id))
        {
            _artworks.Add(picture);
            if (_artworks.Count > ArtworksKept) _artworks.RemoveAt(0);
        }
        return new Shown(reading.Session, reading.Playback, track, picture, old, deadline);
    }

    /// <summary>Sends something to the player. False when it refuses or has just closed.</summary>
    private async Task<bool> AskAsync(Func<Task<bool>> ask)
    {
        try
        {
            return await ask().WaitAsync(ReadTimeout, _time);
        }
        catch (Exception ex)
        {
            _log.LogWarning(ex, "The player did not take the command");
            return false;
        }
        finally
        {
            Wake(MediaParts.All);
        }
    }
}
