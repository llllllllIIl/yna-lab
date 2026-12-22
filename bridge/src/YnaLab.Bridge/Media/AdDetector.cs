namespace YnaLab.Bridge.Media;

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
