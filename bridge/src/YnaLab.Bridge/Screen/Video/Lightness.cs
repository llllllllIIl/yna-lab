namespace YnaLab.Bridge.Screen.Video;

/// <summary>
/// When a whole page changes at once its picture weighs the same whatever the bitrate, and on a slow network it takes its time.
/// So the first one is made lighter, and the ones that follow sharpen it. Pure logic, time passed in.
/// </summary>
public sealed class Lightness
{
    /// <summary>A page full of text at 1920x1080, in bytes, and how much less it weighs with each floor. Measured with a real encoder.</summary>
    private const double WholePage = 140_000, Pixels = 1920 * 1080;
    private static readonly (int Floor, double Weight)[] Steps = [(0, 1), (30, 0.64), (34, 0.47), (38, 0.32), (42, 0.22)];

    /// <summary>Milliseconds on the way that nobody notices; below this share of the page a change is light by itself.</summary>
    private const double Enough = 45, Small = 0.12, Pause = 150;
    private double _lastLarge = double.MinValue;

    /// <summary>The quantizer below which the encoder must not go for this picture; 0 when it is free.</summary>
    public int Floor(double nowMs, double changed, bool isKey, int pixels, double linkBps)
    {
        if (isKey) changed = 1;
        if (changed < Small) return 0;
        // A film or a page that scrolls changes all the time: there the bitrate decides.
        var isSudden = isKey || nowMs - _lastLarge > Pause;
        _lastLarge = nowMs;
        if (!isSudden) return 0;
        var travel = WholePage * changed * pixels / Pixels * 8000 / linkBps;
        foreach (var (floor, weight) in Steps) if (travel * weight <= Enough) return floor;
        return Steps[^1].Floor;
    }
}
