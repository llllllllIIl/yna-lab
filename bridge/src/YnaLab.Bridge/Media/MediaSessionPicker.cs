namespace YnaLab.Bridge.Media;

public sealed record SessionInfo(string AppId, bool IsPlaying);

public static class MediaSessionPicker
{
    /// <summary>Spotify if it plays, whatever plays, Spotify paused, the last one that was playing, the first.</summary>
    public static SessionInfo? Pick(IReadOnlyList<SessionInfo> sessions, string? lastPlaying) =>
        sessions.FirstOrDefault(s => s.IsPlaying && IsSpotify(s))
        ?? sessions.FirstOrDefault(s => s.IsPlaying)
        ?? sessions.FirstOrDefault(IsSpotify)
        ?? sessions.FirstOrDefault(s => s.AppId == lastPlaying)
        ?? sessions.FirstOrDefault();

    private static bool IsSpotify(SessionInfo session) => session.AppId.Contains("Spotify", StringComparison.OrdinalIgnoreCase);
}
