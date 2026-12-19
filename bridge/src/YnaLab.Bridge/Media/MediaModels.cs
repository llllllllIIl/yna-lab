namespace YnaLab.Bridge.Media;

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
    bool IsAd);

public sealed record SessionInfo(string AppId, bool IsPlaying);

public sealed record Artwork(byte[] Bytes, string ContentType);

public enum MediaCommand { Play, Pause, Toggle, Next, Previous, ToggleShuffle, CycleRepeat }

public interface IMediaController
{
    Task<MediaState?> GetAsync();
    Task<Artwork?> GetArtworkAsync();
    Task CommandAsync(MediaCommand c);
}

public interface IVolumeController
{
    int GetMasterPercent();
    void SetMasterPercent(int percent);
    void SetAppMuted(string appId, bool muted);
}

public static class MediaSessionPicker
{
    /// <summary>Spotify first, then whatever is playing, then the first session.</summary>
    public static SessionInfo? Pick(IReadOnlyList<SessionInfo> sessions) =>
        sessions.FirstOrDefault(s => s.AppId.Contains("Spotify", StringComparison.OrdinalIgnoreCase))
        ?? sessions.FirstOrDefault(s => s.IsPlaying)
        ?? sessions.FirstOrDefault();
}

public static class AdDetector
{
    private static readonly string[] AdTitles = ["Advertisement", "Pubblicità", "Spotify", "Spotify Free"];

    /// <summary>
    /// A Spotify ad has "Spotify" as artist or a generic title. Inside the Spotify app it may also have no
    /// artist at all; in a browser that is how ordinary videos look, so there it does not count.
    /// </summary>
    public static bool IsAd(string? title, string? artist, string? sourceApp)
    {
        if (string.IsNullOrWhiteSpace(title)) return false;
        var spotifyApp = sourceApp?.Contains("Spotify", StringComparison.OrdinalIgnoreCase) == true;
        if (spotifyApp && string.IsNullOrWhiteSpace(artist)) return true;
        if (string.Equals(artist?.Trim(), "Spotify", StringComparison.OrdinalIgnoreCase)) return true;
        return AdTitles.Any(t => string.Equals(title.Trim(), t, StringComparison.OrdinalIgnoreCase));
    }

    /// <summary>Same rules, for media known to come from the Spotify app.</summary>
    public static bool IsAd(string? title, string? artist) => IsAd(title, artist, "Spotify");
}
