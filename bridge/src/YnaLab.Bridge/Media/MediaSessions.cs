namespace YnaLab.Bridge.Media;

/// <summary>What may have changed in Windows' media sessions.</summary>
[Flags]
public enum MediaParts
{
    Sessions = 1,
    Track = 2,
    Playback = 4,
    Timeline = 8,
    All = Sessions | Track | Playback | Timeline,
}

public sealed record PlaybackReading(
    bool IsPlaying, bool Shuffle, string Repeat, bool CanSeek, bool CanNext, bool CanPrevious, bool CanShuffle, bool CanRepeat);

/// <summary>Position was true at UpdatedAt, a time written by the player: it can be old or missing.</summary>
public sealed record TimelineReading(TimeSpan Position, TimeSpan Duration, DateTimeOffset UpdatedAt);

/// <summary>Picture: the cover as the player gave it, in any format.</summary>
public sealed record TrackReading(string? Title, string? Artist, string? Album, byte[]? Picture)
{
    public bool IsSameSong(TrackReading other) => Title == other.Title && Artist == other.Artist && Album == other.Album;
}

/// <summary>One player known to Windows. Every call asks Windows and can fail when the player has just closed.</summary>
public interface IMediaSession
{
    string AppId { get; }

    /// <summary>Null when the player is gone.</summary>
    PlaybackReading? ReadPlayback();
    TimelineReading ReadTimeline();
    Task<TrackReading> ReadTrackAsync();
    Task<bool> SendAsync(MediaCommand command);
    Task<bool> SeekAsync(TimeSpan position);
}

/// <summary>Windows' media controls: the same players that the volume flyout shows.</summary>
public interface IMediaSessions
{
    event Action<MediaParts>? Changed;
    Task<IReadOnlyList<IMediaSession>> ListAsync();

    /// <summary>Forgets everything after a failure: the next call starts from nothing.</summary>
    void Reset();
}
