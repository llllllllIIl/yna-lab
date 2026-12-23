using System.Security.Cryptography;

namespace YnaLab.Bridge.Media;

/// <summary>
/// What is playing, as GET /media tells it. HasArtwork with a null ArtworkId: the song has just changed and its
/// cover is on its way.
/// </summary>
public sealed record MediaState(
    string? Title,
    string? Artist,
    string? Album,
    long DurationMs,
    long PositionMs,
    bool IsPlaying,
    bool Shuffle,
    string Repeat,
    string? SourceApp,
    bool HasArtwork,
    bool IsAd,
    string? ArtworkId = null,
    bool CanSeek = false,
    bool CanNext = false,
    bool CanPrevious = false,
    bool CanShuffle = false,
    bool CanRepeat = false);

/// <summary>A cover. Its id comes from the picture itself, so the same id is always the same picture.</summary>
public sealed record Artwork(byte[] Bytes, string ContentType)
{
    public string Id { get; } = Convert.ToHexStringLower(SHA256.HashData(Bytes))[..16];
}

public enum MediaCommand { Play, Pause, Toggle, Next, Previous, ToggleShuffle, CycleRepeat }

public interface IMediaController
{
    /// <summary>Raised on any thread when <see cref="GetAsync"/> would answer something new, except for the position that goes on by itself.</summary>
    event Action? Changed;

    /// <summary>Null when nothing plays. Answers from memory.</summary>
    Task<MediaState?> GetAsync();

    /// <summary>The picture with that id, or the present cover without one: then it waits a moment if the cover is still on its way.</summary>
    Task<Artwork?> GetArtworkAsync(string? id);

    Task CommandAsync(MediaCommand c);

    /// <summary>False when the player cannot do it.</summary>
    Task<bool> SeekAsync(TimeSpan position);
}

public interface IVolumeController
{
    int GetMasterPercent();
    void SetMasterPercent(int percent);

    /// <summary>False when that app has no sound to mute: it is closed or has not played yet.</summary>
    bool SetAppMuted(string appId, bool muted);
}
