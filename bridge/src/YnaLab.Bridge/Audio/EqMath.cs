namespace YnaLab.Bridge.Audio;

/// <summary>The combined response of the ten peaking filters: how much the loudest frequency is raised.</summary>
public static class EqMath
{
    public const double Q = 1;

    /// <summary>Highest gain between 20 Hz and 20 kHz, never below 0: the pre-gain that leaves no clipping is its opposite.</summary>
    public static double PeakGainDb(ReadOnlySpan<float> gainsDb, int sampleRate)
    {
        double peak = 0;
        for (var i = 0; i <= 400; i++)
        {
            var freq = 20 * Math.Pow(1000, i / 400.0);
            double sum = 0;
            for (var band = 0; band < gainsDb.Length; band++)
                if (gainsDb[band] != 0 && IsUsable(band, sampleRate)) sum += PeakingDb(freq, EqPresets.Bands[band], gainsDb[band], sampleRate);
            peak = Math.Max(peak, sum);
        }
        return peak;
    }

    /// <summary>A filter too close to half the sample rate would not be the one its name says.</summary>
    public static bool IsUsable(int band, int sampleRate) => EqPresets.Bands[band] < sampleRate * 0.45;

    private static double PeakingDb(double freq, double center, double gainDb, double sampleRate)
    {
        var c = Coefficients(sampleRate, center, gainDb);
        var phi = Math.Pow(Math.Sin(Math.PI * freq / sampleRate), 2);
        double Power(double x0, double x1, double x2) =>
            Math.Pow(x0 + x1 + x2, 2) - 4 * (x0 * x1 + 4 * x0 * x2 + x1 * x2) * phi + 16 * x0 * x2 * phi * phi;
        return 10 * Math.Log10(Power(c.B0, c.B1, c.B2) / Power(1, c.A1, c.A2));
    }

    /// <summary>Peaking filter of the Audio EQ Cookbook, normalized to a0 = 1.</summary>
    public static (double B0, double B1, double B2, double A1, double A2) Coefficients(double sampleRate, double center, double gainDb)
    {
        var a = Math.Pow(10, gainDb / 40);
        var w = 2 * Math.PI * center / sampleRate;
        var alpha = Math.Sin(w) / (2 * Q);
        var a0 = 1 + alpha / a;
        var middle = -2 * Math.Cos(w) / a0;
        return ((1 + alpha * a) / a0, middle, (1 - alpha * a) / a0, middle, (1 - alpha / a) / a0);
    }
}
