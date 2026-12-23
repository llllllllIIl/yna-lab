using Windows.Media;
using Windows.Media.Control;
using Windows.Storage.Streams;
using Manager = Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager;
using Session = Windows.Media.Control.GlobalSystemMediaTransportControlsSession;
using Status = Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus;

namespace YnaLab.Bridge.Media;

/// <summary>
/// Windows' media controls (SMTC). Works for the Spotify app and for Spotify in a browser, without the Spotify API.
/// </summary>
public sealed class WindowsMediaSessions : IMediaSessions, IDisposable
{
    private Manager? _manager;
    private List<WindowsMediaSession> _sessions = [];
    private volatile bool _listChanged;

    public event Action<MediaParts>? Changed;

    public async Task<IReadOnlyList<IMediaSession>> ListAsync()
    {
        if (_manager is null)
        {
            _manager = await Manager.RequestAsync();
            _manager.SessionsChanged += OnSessionsChanged;
            _listChanged = true;
        }

        var listChanged = _listChanged;
        _listChanged = false;
        var sessions = _manager.GetSessions();
        // Windows gives new objects every time: the ones already followed are kept while the list is the same.
        if (listChanged || !sessions.Select(s => s.SourceAppUserModelId).SequenceEqual(_sessions.Select(s => s.AppId)))
        {
            foreach (var old in _sessions) old.Dispose();
            _sessions = [.. sessions.Select(s => new WindowsMediaSession(s, parts => Changed?.Invoke(parts)))];
        }
        return _sessions;
    }

    public void Reset()
    {
        var (manager, sessions) = (_manager, _sessions);
        (_manager, _sessions) = (null, []);
        foreach (var session in sessions) session.Dispose();
        if (manager is null) return;
        try { manager.SessionsChanged -= OnSessionsChanged; }
        catch (Exception) { /* Windows' side is gone, and its events with it */ }
    }

    public void Dispose() => Reset();

    private void OnSessionsChanged(Manager sender, SessionsChangedEventArgs args)
    {
        _listChanged = true;
        Changed?.Invoke(MediaParts.All);
    }
}

internal sealed class WindowsMediaSession : IMediaSession, IDisposable
{
    private const ulong MaxPictureBytes = 10 * 1024 * 1024;

    private readonly Session _session;
    private readonly Action<MediaParts> _changed;

    public WindowsMediaSession(Session session, Action<MediaParts> changed)
    {
        (_session, _changed, AppId) = (session, changed, session.SourceAppUserModelId);
        session.MediaPropertiesChanged += OnTrack;
        session.PlaybackInfoChanged += OnPlayback;
        session.TimelinePropertiesChanged += OnTimeline;
    }

    public string AppId { get; }

    public PlaybackReading? ReadPlayback()
    {
        if (_session.GetPlaybackInfo() is not { } info) return null;
        var can = info.Controls;
        var repeat = info.AutoRepeatMode switch
        {
            MediaPlaybackAutoRepeatMode.Track => "track",
            MediaPlaybackAutoRepeatMode.List => "list",
            _ => "off",
        };
        return new PlaybackReading(info.PlaybackStatus == Status.Playing, info.IsShuffleActive ?? false, repeat,
            can.IsPlaybackPositionEnabled, can.IsNextEnabled, can.IsPreviousEnabled, can.IsShuffleEnabled, can.IsRepeatEnabled);
    }

    public TimelineReading ReadTimeline()
    {
        var line = _session.GetTimelineProperties();
        return new TimelineReading(line.Position - line.StartTime, line.EndTime - line.StartTime, line.LastUpdatedTime);
    }

    public async Task<TrackReading> ReadTrackAsync()
    {
        var track = await _session.TryGetMediaPropertiesAsync();
        return new TrackReading(track.Title, track.Artist, track.AlbumTitle, await ReadPictureAsync(track.Thumbnail));
    }

    public async Task<bool> SendAsync(MediaCommand command)
    {
        var info = _session.GetPlaybackInfo();
        return command switch
        {
            MediaCommand.Play => await _session.TryPlayAsync(),
            MediaCommand.Pause => await _session.TryPauseAsync(),
            MediaCommand.Toggle => await _session.TryTogglePlayPauseAsync(),
            MediaCommand.Next => await _session.TrySkipNextAsync(),
            MediaCommand.Previous => await _session.TrySkipPreviousAsync(),
            MediaCommand.ToggleShuffle => await _session.TryChangeShuffleActiveAsync(!(info.IsShuffleActive ?? false)),
            MediaCommand.CycleRepeat => await _session.TryChangeAutoRepeatModeAsync(info.AutoRepeatMode switch
            {
                MediaPlaybackAutoRepeatMode.None => MediaPlaybackAutoRepeatMode.List,
                MediaPlaybackAutoRepeatMode.List => MediaPlaybackAutoRepeatMode.Track,
                _ => MediaPlaybackAutoRepeatMode.None,
            }),
            _ => false,
        };
    }

    public async Task<bool> SeekAsync(TimeSpan position) =>
        await _session.TryChangePlaybackPositionAsync((_session.GetTimelineProperties().StartTime + position).Ticks);

    public void Dispose()
    {
        try
        {
            _session.MediaPropertiesChanged -= OnTrack;
            _session.PlaybackInfoChanged -= OnPlayback;
            _session.TimelinePropertiesChanged -= OnTimeline;
        }
        catch (Exception)
        {
            // The player has closed, and its events with it.
        }
    }

    private void OnTrack(Session sender, MediaPropertiesChangedEventArgs args) => _changed(MediaParts.Track);
    private void OnPlayback(Session sender, PlaybackInfoChangedEventArgs args) => _changed(MediaParts.Playback);
    private void OnTimeline(Session sender, TimelinePropertiesChangedEventArgs args) => _changed(MediaParts.Timeline);

    private static async Task<byte[]?> ReadPictureAsync(IRandomAccessStreamReference? picture)
    {
        if (picture is null) return null;
        try
        {
            using var stream = await picture.OpenReadAsync();
            if (stream.Size is 0 or > MaxPictureBytes) return null;
            var bytes = new byte[stream.Size];
            using var reader = new DataReader(stream);
            await reader.LoadAsync((uint)stream.Size);
            reader.ReadBytes(bytes);
            return bytes;
        }
        catch (Exception)
        {
            return null; // the song changed while its picture was being read: the next event brings the right one
        }
    }
}
