namespace YnaLab.Bridge.Audio;

public static class PcmConversion
{
    private const float Beside = 0.70710678f; // -3 dB, what ffmpeg uses for the center and the surround channels

    public static void ToInt16(ReadOnlySpan<float> samples, Span<short> target)
    {
        for (var i = 0; i < samples.Length; i++)
            target[i] = (short)Math.Clamp(MathF.Round(samples[i] * 32768f), short.MinValue, short.MaxValue);
    }

    /// <summary>The phone always gets two channels. Speaker order is the one of Windows: quadraphonic, 5.1 and 7.1 are mixed down.</summary>
    public static float[] ToStereo(float[] samples, int channels)
    {
        if (channels == 2) return samples;
        var stereo = new float[samples.Length / channels * 2];
        for (int from = 0, to = 0; to < stereo.Length; from += channels, to += 2)
        {
            var frame = samples.AsSpan(from, channels);
            var (left, right) = (frame[0], channels == 1 ? frame[0] : frame[1]);
            if (channels >= 6)
            {
                left += Beside * frame[2];
                right += Beside * frame[2];
            }
            // The surround channels come in pairs at the end: after left and right, or after center and subwoofer too.
            if (channels is 4 or 6 or 8)
            {
                for (var pair = channels == 4 ? 2 : 4; pair < channels; pair += 2)
                {
                    left += Beside * frame[pair];
                    right += Beside * frame[pair + 1];
                }
            }
            stereo[to] = left;
            stereo[to + 1] = right;
        }
        return stereo;
    }
}
