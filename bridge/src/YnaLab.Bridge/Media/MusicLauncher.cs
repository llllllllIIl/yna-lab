using System.Diagnostics;
using Microsoft.Win32;

namespace YnaLab.Bridge.Media;

/// <summary>Opens a link on the PC as a double click would.</summary>
public interface IMusicLauncher
{
    bool HasSpotifyApp { get; }
    void Open(string link);
}

public sealed class WindowsMusicLauncher : IMusicLauncher
{
    public bool HasSpotifyApp
    {
        get
        {
            using var protocol = Registry.ClassesRoot.OpenSubKey("spotify");
            return protocol is not null;
        }
    }

    public void Open(string link) => Process.Start(new ProcessStartInfo(link) { UseShellExecute = true })?.Dispose();
}

/// <summary>
/// The Spotify search for a text written on the phone. The phone never sends a link: whatever it writes ends up
/// escaped inside this one.
/// </summary>
public static class SpotifyLink
{
    public const int MaxQueryLength = 100;

    public static bool IsValid(string query) => query.Length <= MaxQueryLength && !query.Any(char.IsControl);

    /// <summary>An empty text opens the home page.</summary>
    public static string For(string query, bool app)
    {
        var text = Uri.EscapeDataString(query);
        if (app) return text.Length == 0 ? "spotify:" : "spotify:search:" + text;
        return "https://open.spotify.com/" + (text.Length == 0 ? "" : "search/" + text);
    }
}
