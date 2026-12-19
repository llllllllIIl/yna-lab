using NAudio.Dsp;
using YnaLab.Bridge.Config;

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

/// <summary>Current equalizer settings, persisted in config.json. Version changes on every Set.</summary>
public sealed class EqState
{
    private readonly ConfigStore _config;
    private volatile EqSettings _current;
    private int _version;

    public EqState(ConfigStore config)
    {
        _config = config;
        var c = config.Load();
        _current = EqPresets.IsValid(c.EqGainsDb) ? new EqSettings(c.EqGainsDb!, c.EqPreset ?? "custom") : EqPresets.Flat;
    }

    public EqSettings Current => _current;
    public int Version => Volatile.Read(ref _version);

    public void Set(EqSettings settings)
    {
        if (!EqPresets.IsValid(settings.GainsDb)) throw new ArgumentException("10 bande tra -12 e +12 dB", nameof(settings));
        _current = settings with { GainsDb = (float[])settings.GainsDb.Clone() };
        _config.Update(c => { c.EqGainsDb = _current.GainsDb; c.EqPreset = _current.Preset; });
        Interlocked.Increment(ref _version);
    }
}

/// <summary>Ten peaking filters per channel on interleaved float samples; all-zero gains bypass it entirely.</summary>
public sealed class Equalizer(int sampleRate, int channels)
{
    private const float Q = 1.0f;
    private BiQuadFilter[][] _filters = [];

    public void Apply(EqSettings settings)
    {
        var active = new List<(float Freq, float Gain)>();
        for (var i = 0; i < EqPresets.Bands.Length; i++)
        {
            var gain = settings.GainsDb[i];
            if (gain != 0 && EqPresets.Bands[i] < sampleRate * 0.45f) active.Add((EqPresets.Bands[i], gain));
        }
        _filters = Enumerable.Range(0, channels)
            .Select(_ => active.Select(b => BiQuadFilter.PeakingEQ(sampleRate, b.Freq, Q, b.Gain)).ToArray())
            .ToArray();
    }

    public void Process(Span<float> interleaved)
    {
        var filters = _filters;
        if (filters.Length == 0 || filters[0].Length == 0) return;
        for (var i = 0; i < interleaved.Length; i++)
        {
            var sample = interleaved[i];
            foreach (var f in filters[i % channels]) sample = f.Transform(sample);
            interleaved[i] = sample;
        }
    }
}
