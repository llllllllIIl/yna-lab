namespace YnaLab.Bridge.Audio;

public sealed record EqSettings(float[] GainsDb, string Preset);

public static class EqPresets
{
    public static readonly float[] Bands = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];
    public const float MinDb = -12, MaxDb = 12;

    public static readonly EqSettings Flat = new(new float[10], "flat");

    public static readonly IReadOnlyDictionary<string, EqSettings> All = new Dictionary<string, EqSettings>
    {
        ["flat"] = Flat,
        ["bass"] = new([6, 5, 4, 2, 0, 0, 0, 0, 0, 0], "bass"),
        ["vocal"] = new([-2, -2, -1, 0, 2, 4, 4, 2, 0, -1], "vocal"),
        ["treble"] = new([0, 0, 0, 0, 0, 1, 3, 5, 6, 6], "treble"),
    };

    public static bool IsValid(float[]? gains) =>
        gains is { Length: 10 } && gains.All(g => float.IsFinite(g) && g is >= MinDb and <= MaxDb);
}
