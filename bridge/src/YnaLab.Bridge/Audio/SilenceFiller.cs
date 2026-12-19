namespace YnaLab.Bridge.Audio;

/// <summary>
/// WASAPI loopback delivers nothing while the PC is silent. The phone's player gives up on a stream
/// that stops, so gaps longer than 100 ms are filled with silence (at most one second per call).
/// </summary>
public sealed class SilenceFiller(int sampleRate, int channels)
{
    public static readonly TimeSpan Threshold = TimeSpan.FromMilliseconds(100);
    private static readonly TimeSpan Max = TimeSpan.FromSeconds(1);

    public byte[] Fill(TimeSpan sinceLastData)
    {
        if (sinceLastData <= Threshold) return [];
        var duration = sinceLastData > Max ? Max : sinceLastData;
        var frames = (int)Math.Round(duration.TotalSeconds * sampleRate);
        return new byte[frames * channels * sizeof(float)];
    }
}
