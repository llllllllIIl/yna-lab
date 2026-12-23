using System.Net.Http.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Audio;
using YnaLab.Bridge.Config;

namespace YnaLab.Bridge.Tests;

public class EqualizerTests
{
    private const int Rate = 48000;

    private static float[] Stereo(int frames, Func<int, double> left, Func<int, double> right)
    {
        var samples = new float[frames * 2];
        for (var i = 0; i < frames; i++)
        {
            samples[2 * i] = (float)left(i);
            samples[2 * i + 1] = (float)right(i);
        }
        return samples;
    }

    private static double Sine(double freq, int i) => Math.Sin(2 * Math.PI * freq * i / Rate);

    private static double LevelDb(ReadOnlySpan<float> samples)
    {
        double sum = 0;
        foreach (var s in samples) sum += (double)s * s;
        return 10 * Math.Log10(sum / samples.Length);
    }

    /// <summary>Feeds the equalizer the way the sound card does: about 10 ms at a time, never a round number.</summary>
    private static void InBlocks(SmoothEqualizer eq, float[] samples, Action<int>? before = null)
    {
        for (int at = 0, n = 0; at < samples.Length; at += 882, n++)
        {
            before?.Invoke(n);
            eq.Process(samples.AsSpan(at, Math.Min(882, samples.Length - at)));
        }
    }

    [Theory]
    [InlineData("flat", 0)]
    [InlineData("bass", 8.4)]
    [InlineData("vocal", 6.0)]
    [InlineData("treble", 8.3)]
    public void Pre_gain_is_the_combined_peak_of_the_bands(string preset, double expected) =>
        Assert.Equal(expected, EqMath.PeakGainDb(EqPresets.All[preset].GainsDb, Rate), 0.1);

    [Fact]
    public void A_boosted_band_stands_out_and_nothing_gets_louder_than_the_original()
    {
        var gains = new float[10];
        gains[5] = 12; // 1 kHz
        double Change(double freq)
        {
            var eq = new SmoothEqualizer(Rate, 2, gains);
            var signal = Stereo(Rate, i => 0.1 * Sine(freq, i), i => 0.1 * Sine(freq, i));
            var before = LevelDb(signal);
            eq.Process(signal);
            return LevelDb(signal.AsSpan(Rate)) - before; // second half: filter settled
        }

        Assert.Equal(0, Change(1000), 0.2);
        Assert.Equal(-12, Change(50), 0.3);
    }

    [Fact]
    public void Channels_do_not_mix()
    {
        var eq = new SmoothEqualizer(Rate, 2, EqPresets.All["bass"].GainsDb);
        var signal = Stereo(4800, i => 0.5 * Sine(100, i), _ => 0);

        eq.Process(signal);

        for (var i = 1; i < signal.Length; i += 2) Assert.Equal(0, signal[i]);
    }

    [Theory]
    [InlineData("bass", 45)]
    [InlineData("bass", 64)]
    [InlineData("vocal", 2800)]
    [InlineData("treble", 11000)]
    public void Going_to_a_preset_and_back_never_exceeds_full_scale(string preset, double freq)
    {
        var eq = new SmoothEqualizer(Rate, 2, EqPresets.Flat.GainsDb);
        var signal = Stereo(Rate * 2, i => Sine(freq, i), i => Sine(freq, i));

        InBlocks(eq, signal, n =>
        {
            if (n == 30) eq.SetTarget(EqPresets.All[preset].GainsDb);
            if (n == 100) eq.SetTarget(EqPresets.Flat.GainsDb);
        });

        Assert.InRange(signal.Max(Math.Abs), 0.9, 1.01);
    }

    [Fact]
    public void Dragging_a_band_makes_no_steps()
    {
        var eq = new SmoothEqualizer(Rate, 2, EqPresets.Flat.GainsDb);
        var signal = Stereo(Rate * 2, i => 0.5 * Sine(60, i), i => 0.5 * Sine(60, i));
        var natural = LargestBend(signal);

        InBlocks(eq, signal, n =>
        {
            var gains = new float[10];
            gains[1] = n % 2 == 0 ? 12 : -12; // far worse than a finger
            if (n is > 20 and < 150) eq.SetTarget(gains);
        });

        Assert.InRange(LargestBend(signal), 0, natural * 40); // a click is thousands of times more
    }

    /// <summary>The second difference of a slow sine is tiny; a click makes it jump.</summary>
    private static double LargestBend(float[] s)
    {
        double worst = 0;
        for (var i = 4; i < s.Length; i += 2) worst = Math.Max(worst, Math.Abs(s[i] - 2.0 * s[i - 2] + s[i - 4]));
        return worst;
    }

    [Fact]
    public void Bands_above_the_sample_rate_are_left_alone()
    {
        var gains = new float[10];
        gains[9] = 12; // 16 kHz does not exist at 22050 Hz
        var signal = Stereo(2000, i => 0.3 * Sine(3000, i), i => 0.3 * Sine(3000, i));
        var copy = (float[])signal.Clone();

        new SmoothEqualizer(22050, 2, gains).Process(copy);

        Assert.Equal(signal, copy);
    }

    [Fact]
    public async Task Settings_are_saved_once_one_second_after_the_last_change()
    {
        var time = new FakeTimeProvider();
        using var app = new TestApp(s => s.AddSingleton<TimeProvider>(time));
        var client = app.CreateAuthorizedClient();
        var store = app.Services.GetRequiredService<ConfigStore>();

        for (var gain = 1; gain <= 6; gain++)
        {
            var gains = new float[10];
            gains[0] = gain;
            (await client.PostAsJsonAsync("/audio/eq", new { gainsDb = gains, preset = "custom" })).EnsureSuccessStatusCode();
            time.Advance(TimeSpan.FromMilliseconds(900));
        }
        Assert.Null(store.Load().EqGainsDb);

        time.Advance(TimeSpan.FromMilliseconds(100));
        Assert.Equal(6, store.Load().EqGainsDb![0]);
    }

    [Fact]
    public void A_change_made_just_before_closing_is_not_lost()
    {
        var store = new ConfigStore(Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json"));
        using (var eq = new EqState(store, new FakeTimeProvider(), NullLogger<EqState>.Instance))
            eq.Set(EqPresets.All["vocal"]);

        Assert.Equal("vocal", store.Load().EqPreset);
    }
}
