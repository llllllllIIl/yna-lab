using Windows.Media.Control;
using Windows.Storage.Streams;

namespace YnaLab.Bridge.Media;

/// <summary>
/// Windows' media controls (SMTC): the same session the volume flyout shows. Works for the Spotify app
/// and for Spotify in a browser, without the Spotify API.
/// </summary>
public sealed class WindowsMediaController : IMediaController
{
    private GlobalSystemMediaTransportControlsSessionManager? _manager;

    private async Task<GlobalSystemMediaTransportControlsSession?> SessionAsync()
    {
        _manager ??= await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
        var sessions = _manager.GetSessions();
        var infos = sessions.Select(s => new SessionInfo(s.SourceAppUserModelId,
            s.GetPlaybackInfo()?.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing)).ToList();
        var pick = MediaSessionPicker.Pick(infos);
        return pick is null ? null : sessions.FirstOrDefault(s => s.SourceAppUserModelId == pick.AppId);
    }

    public async Task<MediaState?> GetAsync()
    {
        var session = await SessionAsync();
        if (session is null) return null;

        var props = await session.TryGetMediaPropertiesAsync();
        var playback = session.GetPlaybackInfo();
        var timeline = session.GetTimelineProperties();
        var playing = playback.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;

        var position = timeline.Position;
        if (playing) position += DateTimeOffset.Now - timeline.LastUpdatedTime;
        var duration = timeline.EndTime - timeline.StartTime;
        if (duration > TimeSpan.Zero && position > duration) position = duration;
        if (position < TimeSpan.Zero) position = TimeSpan.Zero;

        var repeat = playback.AutoRepeatMode switch
        {
            Windows.Media.MediaPlaybackAutoRepeatMode.Track => "track",
            Windows.Media.MediaPlaybackAutoRepeatMode.List => "list",
            _ => "off",
        };

        return new MediaState(
            props.Title, props.Artist, props.AlbumTitle,
            (long)duration.TotalMilliseconds, (long)position.TotalMilliseconds,
            playing, playback.IsShuffleActive ?? false, repeat,
            session.SourceAppUserModelId, props.Thumbnail is not null,
            AdDetector.IsAd(props.Title, props.Artist, session.SourceAppUserModelId));
    }

    public async Task<Artwork?> GetArtworkAsync()
    {
        var session = await SessionAsync();
        if (session is null) return null;
        var props = await session.TryGetMediaPropertiesAsync();
        if (props.Thumbnail is null) return null;

        using var stream = await props.Thumbnail.OpenReadAsync();
        var bytes = new byte[stream.Size];
        using var reader = new DataReader(stream);
        await reader.LoadAsync((uint)stream.Size);
        reader.ReadBytes(bytes);
        var type = string.IsNullOrEmpty(stream.ContentType) ? "image/png" : stream.ContentType;
        return new Artwork(bytes, type);
    }

    public async Task CommandAsync(MediaCommand c)
    {
        var session = await SessionAsync();
        if (session is null) return;
        var playback = session.GetPlaybackInfo();
        _ = c switch
        {
            MediaCommand.Play => await session.TryPlayAsync(),
            MediaCommand.Pause => await session.TryPauseAsync(),
            MediaCommand.Toggle => await session.TryTogglePlayPauseAsync(),
            MediaCommand.Next => await session.TrySkipNextAsync(),
            MediaCommand.Previous => await session.TrySkipPreviousAsync(),
            MediaCommand.ToggleShuffle => await session.TryChangeShuffleActiveAsync(!(playback.IsShuffleActive ?? false)),
            MediaCommand.CycleRepeat => await session.TryChangeAutoRepeatModeAsync(playback.AutoRepeatMode switch
            {
                Windows.Media.MediaPlaybackAutoRepeatMode.None => Windows.Media.MediaPlaybackAutoRepeatMode.List,
                Windows.Media.MediaPlaybackAutoRepeatMode.List => Windows.Media.MediaPlaybackAutoRepeatMode.Track,
                _ => Windows.Media.MediaPlaybackAutoRepeatMode.None,
            }),
            _ => false,
        };
    }
}
