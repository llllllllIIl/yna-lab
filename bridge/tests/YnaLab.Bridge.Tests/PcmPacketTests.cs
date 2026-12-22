using System.Runtime.InteropServices;
using YnaLab.Bridge.Audio;

namespace YnaLab.Bridge.Tests;

public class PcmPacketTests
{
    private const long Frequency = 10_000_000;

    private static short[] Samples(PcmCutter.Cut cut) => MemoryMarshal.Cast<byte, short>(cut.Payload).ToArray();

    [Theory]
    [InlineData(0f, 0)]
    [InlineData(0.5f, 16384)]
    [InlineData(-0.5f, -16384)]
    [InlineData(1f, 32767)]
    [InlineData(-1f, -32768)]
    [InlineData(1.7f, 32767)]
    [InlineData(-3f, -32768)]
    [InlineData(100.4f / 32768, 100)]
    [InlineData(100.6f / 32768, 101)]
    [InlineData(-100.6f / 32768, -101)]
    [InlineData(float.PositiveInfinity, 32767)]
    [InlineData(float.NaN, 0)]
    public void Float_samples_are_rounded_and_clipped(float sample, short expected)
    {
        var target = new short[1];
        PcmConversion.ToInt16([sample], target);
        Assert.Equal(expected, target[0]);
    }

    [Fact]
    public void Every_sample_comes_out_once_whatever_the_blocks_are()
    {
        var random = new Random(7);
        var input = Enumerable.Range(0, 2 * 44100).Select(i => (float)(random.NextDouble() * 2 - 1)).ToArray(); // one second
        var cutter = new PcmCutter(44100, Frequency);
        var output = new List<short>();
        var at = 0;
        while (at < input.Length)
        {
            var frames = Math.Min(random.Next(0, 2500), (input.Length - at) / 2);
            foreach (var cut in cutter.Add(input.AsSpan(at, frames * 2), at / 2 * Frequency / 44100))
            {
                Assert.Equal(882, cut.Frames);
                Assert.Equal(882 * 4, cut.Payload.Length);
                Assert.Equal(output.Count / 2 * 1000.0 / 44100, cut.CapturedAt * 1000.0 / Frequency, 0.01); // milliseconds
                output.AddRange(Samples(cut));
            }
            at += frames * 2;
        }
        Assert.Equal(50, output.Count / 1764);

        var expected = new short[input.Length];
        PcmConversion.ToInt16(input, expected);
        Assert.Equal(expected, output);
        Assert.Null(cutter.Flush());
    }

    [Fact]
    public void What_is_left_can_be_flushed_as_a_short_packet()
    {
        var cutter = new PcmCutter(48000, Frequency);
        Assert.Empty(cutter.Add(Enumerable.Repeat(0.25f, 2 * 100).ToArray(), 5000));

        var rest = cutter.Flush()!.Value;

        Assert.Equal((100, 5000L), (rest.Frames, rest.CapturedAt));
        Assert.All(Samples(rest), s => Assert.Equal(8192, s));
        Assert.Null(cutter.Flush());
    }

    [Fact]
    public void Any_number_of_channels_becomes_stereo()
    {
        Assert.Equal([0.5f, 0.5f, -1f, -1f], PcmConversion.ToStereo([0.5f, -1f], 1));
        float[] stereo = [0.1f, 0.2f];
        Assert.Same(stereo, PcmConversion.ToStereo(stereo, 2));
        // 5.1: left, right, center, subwoofer, back left, back right.
        var mixed = PcmConversion.ToStereo([0.1f, 0.2f, 0.4f, 1f, 0.2f, 0f], 6);
        Assert.Equal(0.1 + 0.7071 * (0.4 + 0.2), mixed[0], 0.001);
        Assert.Equal(0.2 + 0.7071 * 0.4, mixed[1], 0.001);
        // 7.1 adds the two sides; quadraphonic has no center.
        Assert.Equal(0.7071, PcmConversion.ToStereo([0, 0, 0, 0, 0, 0, 1f, 0], 8)[0], 0.001);
        Assert.Equal(0.7071, PcmConversion.ToStereo([0, 0, 1f, 0], 4)[0], 0.001);
        Assert.Equal(0, PcmConversion.ToStereo([0, 0, 1f, 0], 4)[1]);
    }

    [Fact]
    public void Packet_header_is_sixteen_little_endian_bytes()
    {
        var bytes = new byte[AudioPacketHeader.Size];
        AudioPacketHeader.Write(bytes, lost: true, silence: false, frames: 0x0372, number: 0x01020304, milliseconds: 0x1122334455);
        Assert.Equal([1, 1, 0x72, 0x03, 4, 3, 2, 1, 0x55, 0x44, 0x33, 0x22, 0x11, 0, 0, 0], bytes);

        AudioPacketHeader.Write(bytes, lost: false, silence: true, frames: 1, number: 0, milliseconds: 0);
        Assert.Equal(2, bytes[1]);
    }
}
