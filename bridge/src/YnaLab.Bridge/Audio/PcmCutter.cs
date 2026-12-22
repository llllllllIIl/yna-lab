using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Audio;

/// <summary>
/// Turns the irregular blocks of the sound card into packets of exactly 20 ms of 16-bit stereo. Every sample comes
/// out once, in order; each packet knows when its first sample was captured.
/// </summary>
public sealed class PcmCutter(int sampleRate, long timestampFrequency)
{
    public readonly record struct Cut(int Frames, long CapturedAt, byte[] Payload);

    private const int Channels = 2;
    private readonly short[] _pending = new short[FramesPerPacket(sampleRate) * Channels];
    private int _count;
    private long _capturedAt;

    public int SampleRate => sampleRate;

    public static int FramesPerPacket(int sampleRate) => sampleRate / 50;

    public List<Cut> Add(ReadOnlySpan<float> stereo, long capturedAt)
    {
        var cuts = new List<Cut>();
        for (var at = 0; at < stereo.Length;)
        {
            if (_count == 0) _capturedAt = capturedAt + (long)(at / Channels) * timestampFrequency / sampleRate;
            var n = Math.Min(_pending.Length - _count, stereo.Length - at);
            PcmConversion.ToInt16(stereo.Slice(at, n), _pending.AsSpan(_count));
            _count += n;
            at += n;
            if (_count == _pending.Length) cuts.Add(Take());
        }
        return cuts;
    }

    /// <summary>The samples that do not fill a packet yet, or null: for when nothing will follow them soon.</summary>
    public Cut? Flush() => _count == 0 ? null : Take();

    private Cut Take()
    {
        var cut = new Cut(_count / Channels, _capturedAt, MemoryMarshal.AsBytes(_pending.AsSpan(0, _count)).ToArray());
        _count = 0;
        return cut;
    }
}
