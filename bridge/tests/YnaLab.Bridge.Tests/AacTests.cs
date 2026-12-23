using YnaLab.Bridge.Audio;

namespace YnaLab.Bridge.Tests;

public class AacTests
{
    /// <summary>One ADTS frame around the payload; with a checksum the header is nine bytes instead of seven.</summary>
    internal static byte[] Adts(byte[] payload, bool checksum = false)
    {
        var header = checksum ? 9 : 7;
        var length = header + payload.Length;
        var frame = new byte[length];
        frame[0] = 0xFF;
        frame[1] = (byte)(checksum ? 0xF0 : 0xF1);
        frame[2] = 0x50; // AAC-LC, 44.1 kHz
        frame[3] = (byte)(0x80 | length >> 11); // two channels
        frame[4] = (byte)(length >> 3);
        frame[5] = (byte)(length << 5 | 0x1F);
        frame[6] = 0xFC;
        payload.CopyTo(frame, header);
        return frame;
    }

    private static byte[] Payload(Random random, int length)
    {
        var bytes = new byte[length];
        random.NextBytes(bytes);
        return bytes;
    }

    [Fact]
    public void Adts_frames_are_cut_whatever_the_chunks_are()
    {
        for (var seed = 0; seed < 50; seed++)
        {
            var random = new Random(seed);
            var payloads = Enumerable.Range(0, 60).Select(_ => Payload(random, random.Next(1, 1500))).ToList();
            var stream = payloads.SelectMany((p, i) => Adts(p, checksum: i % 7 == 3)).ToArray();
            var framer = new AdtsFramer();
            var output = new List<byte[]>();
            for (var at = 0; at < stream.Length;)
            {
                var n = Math.Min(random.Next(1, 900), stream.Length - at);
                output.AddRange(framer.Push(stream.AsSpan(at, n)));
                at += n;
            }
            Assert.Equal(payloads, output);
        }
    }

    [Fact]
    public void Adts_framer_finds_its_way_again_after_garbage()
    {
        var framer = new AdtsFramer();
        byte[] good = [1, 2, 3, 4];

        var frames = framer.Push([0x00, 0xFF, 0x12, 0xFF, .. Adts(good), .. Adts(good)]);

        Assert.Equal([good, good], frames);
    }

    private const long Frequency = 1_000_000; // microseconds

    [Fact]
    public void Aac_frames_carry_the_time_of_the_sound_inside_them()
    {
        var timeline = new EncoderTimeline(48000, 48000, Frequency);
        for (var i = 0; i < 10; i++) timeline.Fed(1_000_000 + i * 10_000, 480, lost: false);

        // The encoder delays the sound by one frame: the first one is only its run-up.
        Assert.Equal(1_000_000 - 21_333, timeline.Next().CapturedAt, 2.0);
        Assert.Equal(1_000_000, timeline.Next().CapturedAt, 2.0);
        Assert.Equal(1_000_000 + 21_333, timeline.Next().CapturedAt, 2.0);
    }

    [Fact]
    public void A_pause_moves_the_time_and_a_hole_is_reported_once()
    {
        var timeline = new EncoderTimeline(48000, 48000, Frequency);
        timeline.Fed(0, 2048, lost: false);
        timeline.Fed(10_000_000, 1024, lost: true);
        timeline.Fed(10_021_333, 1024, lost: false);

        Assert.False(timeline.Next().Lost);
        Assert.False(timeline.Next().Lost);
        var third = timeline.Next();
        Assert.Equal((21_333, false), ((int)third.CapturedAt, third.Lost));
        var fourth = timeline.Next();
        Assert.Equal((10_000_000, true), ((int)fourth.CapturedAt, fourth.Lost));
        Assert.False(timeline.Next().Lost);
    }

    [Fact]
    public void Time_is_right_when_the_encoder_also_changes_the_sample_rate()
    {
        var timeline = new EncoderTimeline(96000, 48000, Frequency);
        for (var i = 0; i < 100; i++) timeline.Fed(i * 10_000, 960, lost: false);

        for (var i = 0; i < 20; i++) Assert.Equal((i - 1) * 21_333.3, timeline.Next().CapturedAt, 3.0);
    }
}
