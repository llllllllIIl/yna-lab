using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using YnaLab.Bridge.Audio;

namespace YnaLab.Bridge.Tests;

/// <summary>What goes out in each codec: packets, silence, encoders that die.</summary>
public class AudioCodecTests
{
    private static double Milliseconds(AudioRig rig, long start, AudioPacket packet) => rig.Time.GetElapsedTime(start, packet.CapturedAt).TotalMilliseconds;

    [Fact]
    public async Task Pcm_packets_hold_every_sample_and_the_end_of_the_sound_does_not_wait()
    {
        using var rig = new AudioRig(); // without any encoder: this codec must not need one
        var start = rig.Time.GetTimestamp();
        await using var reader = new PacketReader(await rig.ListenAsync());

        rig.Play(5);
        rig.Quiet(1000);

        var packets = await reader.NextAsync(5);
        Assert.Equal([960, 960, 480, 9600, 9600], packets.Select(p => p.Packet.Frames));
        Assert.Equal([0, 20, 40, 50, 250], packets.Select(p => Milliseconds(rig, start, p.Packet)));
        Assert.Equal([false, false, false, true, true], packets.Select(p => p.Packet.Silence));
        Assert.Equal([0u, 1, 2, 3, 4], packets.Select(p => p.Number));
        Assert.All(packets, p => Assert.False(p.Lost));
        Assert.Equal(Enumerable.Range(1, 5 * 960).Select(i => (short)i), packets.SelectMany(p => AudioRig.Samples(p.Packet)));
        Assert.All(packets.Skip(3), p => Assert.True(p.Packet.Payload.IsEmpty));
    }

    [Fact]
    public async Task Who_arrives_while_the_pc_is_quiet_gets_a_sign_of_life_at_once()
    {
        using var rig = new AudioRig();
        await using var first = new PacketReader(await rig.ListenAsync());
        rig.Quiet(50);
        Assert.True((await first.NextAsync()).Packet.Silence);
        rig.Quiet(100);

        await using var second = new PacketReader(await rig.ListenAsync());
        rig.Quiet(50);

        var hello = await second.NextAsync();
        Assert.Equal((0u, true), (hello.Number, hello.Packet.Silence));
        Assert.InRange(hello.Packet.Frames, 1, 7200); // at most the 150 ms since the last one
    }

    [Fact]
    public async Task A_program_that_plays_nothing_counts_as_quiet_after_a_second()
    {
        using var rig = new AudioRig();
        await using var reader = new PacketReader(await rig.ListenAsync());

        rig.Play(90, level: 0);
        Assert.All(await reader.NextAsync(45), p => Assert.Equal((false, 960), (p.Packet.Silence, p.Packet.Frames)));
        rig.Play(50, level: 0);
        rig.Play(2, level: 0.5f);

        Assert.All(await reader.NextAsync(5), p => Assert.Equal((false, 960), (p.Packet.Silence, p.Packet.Frames)));
        var silence = await reader.NextAsync(2);
        Assert.All(silence, p => Assert.True(p.Packet.Silence));
        Assert.All(AudioRig.Samples((await reader.NextAsync()).Packet), s => Assert.Equal(16384, s));
    }

    [Fact]
    public async Task Surround_sound_reaches_the_phone_as_stereo()
    {
        using var rig = new AudioRig();
        rig.Source.Format = new PcmFormat(48000, 6);
        await using var reader = new PacketReader(await rig.ListenAsync());

        rig.Play(2, level: 0.25f);

        var packet = (await reader.NextAsync()).Packet;
        Assert.Equal(960, packet.Frames);
        Assert.All(AudioRig.Samples(packet), s => Assert.Equal(19777, s)); // a quarter from the front, center and back 3 dB lower
    }

    /// <summary>Like ffmpeg's AAC encoder: one ADTS frame for every 1024 samples, one frame late. The payload is the first sample.</summary>
    private sealed class AdtsEncoders : IEncoderFactory
    {
        public readonly List<(int InputRate, int OutputRate)> Started = [];
        public int Alive;
        public volatile float LastSample;

        public IAudioEncoder Start(AudioCodec codec, int inputRate, int outputRate, Action<ReadOnlyMemory<byte>> output)
        {
            Assert.Equal(AudioCodec.Aac, codec);
            LastSample = 0;
            lock (Started) Started.Add((inputRate, outputRate));
            Interlocked.Increment(ref Alive);
            return new Encoder(this, output);
        }

        private sealed class Encoder(AdtsEncoders owner, Action<ReadOnlyMemory<byte>> output) : IAudioEncoder
        {
            private readonly List<float> _pending = [.. new float[2048]];
            private int _disposed;

            public void Write(ReadOnlySpan<float> samples)
            {
                _pending.AddRange(samples);
                while (_pending.Count >= 2 * 2048)
                {
                    var bytes = AacTests.Adts(BitConverter.GetBytes(_pending[0]));
                    output(bytes.AsMemory(0, 5)); // a pipe cuts where it likes
                    output(bytes.AsMemory(5));
                    _pending.RemoveRange(0, 2048);
                }
                owner.LastSample = samples[^1];
            }

            public void Dispose()
            {
                if (Interlocked.Exchange(ref _disposed, 1) == 0) Interlocked.Decrement(ref owner.Alive);
            }
        }
    }

    private const float Before = 0.9f;

    /// <summary>What is played while the encoder starts is thrown away: plays until something arrives to the last one.</summary>
    private static Task WarmUpAsync(AudioRig rig, AdtsEncoders encoders, int started = 1) => AudioRig.EventuallyAsync(() =>
    {
        rig.Play(1, level: Before);
        lock (encoders.Started) return encoders.Started.Count == started && encoders.LastSample == Before;
    });

    /// <summary>The number of the first sample of the frame, counting from the end of the warm-up; -1 for all the rest.</summary>
    private static int Position(AudioPacket packet) =>
        !packet.Silence && BitConverter.ToSingle(packet.Payload.Span) is > 0 and < 0.7f and var first ? (int)MathF.Round(first * 32768) - 1 : -1;

    private static async Task<List<AudioListener.Delivery>> PlayedAsync(PacketReader reader, int count)
    {
        var frames = new List<AudioListener.Delivery>();
        while (frames.Count < count)
            if (await reader.NextAsync() is var next && Position(next.Packet) >= 0) frames.Add(next);
        return frames;
    }

    [Fact]
    public async Task Aac_frames_leave_without_their_header_and_with_the_right_time()
    {
        var encoders = new AdtsEncoders();
        using var rig = new AudioRig(encoders);
        await using var one = new PacketReader(await rig.ListenAsync(AudioCodec.Aac));
        await using var two = new PacketReader(await rig.ListenAsync(AudioCodec.Aac));
        await WarmUpAsync(rig, encoders);
        var start = rig.Time.GetTimestamp();

        rig.Play(25);

        var frames = await PlayedAsync(one, 9);
        Assert.Equal(frames.Select(f => f.Packet), (await PlayedAsync(two, 9)).Select(f => f.Packet));
        foreach (var (packet, number, lost) in frames)
        {
            Assert.Equal((1024, 4, false), (packet.Frames, packet.Payload.Length, lost));
            Assert.Equal(Position(packet) / 2 / 48.0, Milliseconds(rig, start, packet), 0.1);
            Assert.Equal(frames[0].Number + (Position(packet) - Position(frames[0].Packet)) / 2048, number);
        }
        Assert.Equal(new AudioFormat(AudioCodec.Aac, 48000, 1024), frames[0].Packet.Format);
        Assert.Equal([(48000, 48000)], encoders.Started);
    }

    [Fact]
    public async Task The_end_of_the_sound_is_pushed_out_of_the_aac_encoder()
    {
        var encoders = new AdtsEncoders();
        using var rig = new AudioRig(encoders);
        await using var reader = new PacketReader(await rig.ListenAsync(AudioCodec.Aac));
        await WarmUpAsync(rig, encoders);

        rig.Play(11);
        rig.Quiet(200);
        while (Position((await reader.NextAsync()).Packet) < 11 * 960 - 2048) { } // the frame with the last sample

        rig.Quiet(400);
        AudioPacket silence;
        do silence = (await reader.NextAsync()).Packet; while (!silence.Silence);
        Assert.True(silence.Payload.IsEmpty);
    }

    [Fact]
    public async Task High_sample_rates_are_not_compressed_as_they_are()
    {
        var encoders = new AdtsEncoders();
        using var rig = new AudioRig(encoders);
        rig.Source.Format = new PcmFormat(192000, 2);

        using var listener = await rig.ListenAsync(AudioCodec.Aac);

        Assert.Equal(new AudioFormat(AudioCodec.Aac, 48000, 1024), listener.Format);
        Assert.Equal([(192000, 48000)], encoders.Started);
    }

    [Fact]
    public async Task After_a_change_of_device_a_new_encoder_goes_on_in_the_same_format()
    {
        var encoders = new AdtsEncoders();
        using var rig = new AudioRig(encoders);
        await using var reader = new PacketReader(await rig.ListenAsync(AudioCodec.Aac));
        await WarmUpAsync(rig, encoders);

        rig.Source.Format = new PcmFormat(44100, 2);
        rig.Source.Interrupt(null);
        rig.Quiet(300);
        await WarmUpAsync(rig, encoders, started: 2);
        rig.Play(10);

        AudioListener.Delivery packet;
        do packet = await reader.NextAsync(); while (!packet.Lost);
        Assert.Equal(48000, packet.Packet.Format.SampleRate);
        Assert.Equal([(48000, 48000), (44100, 48000)], encoders.Started);
        Assert.Equal(1, encoders.Alive);
    }

    [Fact]
    public async Task An_encoder_nobody_uses_is_closed_while_the_others_go_on()
    {
        var encoders = new AdtsEncoders();
        using var rig = new AudioRig(encoders);
        await using var pcm = new PacketReader(await rig.ListenAsync());
        (await rig.ListenAsync(AudioCodec.Aac)).Dispose();
        Assert.Equal(1, encoders.Alive);

        rig.Quiet(10_000);

        await AudioRig.EventuallyAsync(() => encoders.Alive == 0);
        Assert.Equal((1, 0, 1), (rig.Source.Starts, rig.Source.Stops, rig.Awake.Held));
    }

    /// <summary>Every encoder of this factory dies at its second block.</summary>
    private sealed class DyingEncoders : IEncoderFactory
    {
        public int Started;

        public IAudioEncoder Start(AudioCodec codec, int inputRate, int outputRate, Action<ReadOnlyMemory<byte>> output)
        {
            Interlocked.Increment(ref Started);
            return new Encoder(output);
        }

        private sealed class Encoder(Action<ReadOnlyMemory<byte>> output) : IAudioEncoder
        {
            private int _blocks;
            public void Write(ReadOnlySpan<float> samples)
            {
                if (++_blocks > 1) throw new IOException("The pipe is broken.");
                output(MemoryMarshal.AsBytes(samples).ToArray());
            }
            public void Dispose() { }
        }
    }

    [Fact]
    public async Task An_encoder_that_dies_starts_again_three_times_then_the_stream_ends()
    {
        var encoders = new DyingEncoders();
        using var rig = new AudioRig(encoders);
        await using var mp3 = new PacketReader(await rig.ListenAsync(AudioCodec.Mp3));
        await using var pcm = new PacketReader(await rig.ListenAsync());

        rig.Play(20);

        Assert.Equal("Non riesco a comprimere l'audio del PC.", await mp3.EndAsync());
        Assert.Equal(4, encoders.Started);
        Assert.Equal(10, (await pcm.NextAsync(10)).Count); // the other phone has noticed nothing
        Assert.Empty(rig.Events.Messages);
        using var again = await rig.ListenAsync(AudioCodec.Mp3);
        Assert.Equal(5, encoders.Started);
    }

    [Fact]
    public async Task An_encoder_that_dies_now_and_then_is_always_started_again()
    {
        var encoders = new DyingEncoders();
        using var rig = new AudioRig(encoders);
        await using var mp3 = new PacketReader(await rig.ListenAsync(AudioCodec.Mp3));

        for (var started = 1; started <= 8; started++)
        {
            await AudioRig.EventuallyAsync(() => encoders.Started == started);
            rig.Play(1);
            await mp3.NextAsync();
            rig.Time.Advance(TimeSpan.FromSeconds(11)); // the silence that fills this pause is the block it dies on
        }
    }

    private sealed class SlowEncoders : IEncoderFactory
    {
        public readonly ManualResetEventSlim Release = new();
        public readonly ConcurrentQueue<float> Heard = new(); // the first sample of each block

        public IAudioEncoder Start(AudioCodec codec, int inputRate, int outputRate, Action<ReadOnlyMemory<byte>> output)
        {
            Release.Wait();
            return new FakeEncoder(bytes =>
            {
                Heard.Enqueue(MemoryMarshal.Cast<byte, float>(bytes.Span)[0]);
                output(bytes);
            });
        }
    }

    [Fact]
    public async Task Who_waits_for_the_encoder_hears_that_the_capture_is_lost()
    {
        var encoders = new SlowEncoders();
        using var rig = new AudioRig(encoders);
        await using var pcm = new PacketReader(await rig.ListenAsync());
        var waiting = rig.ListenAsync(AudioCodec.Mp3);

        rig.Source.StartError = new InvalidOperationException("no device");
        rig.Source.Interrupt(new InvalidOperationException("device removed"));
        rig.Quiet(4_000);
        await pcm.EndAsync();
        encoders.Release.Set();

        await Assert.ThrowsAsync<AudioUnavailableException>(() => waiting);
    }

    [Fact]
    public async Task The_mp3_is_equalized()
    {
        var encoders = new FakeEncoderFactory();
        using var rig = new AudioRig(encoders);
        rig.Eq.Set(EqPresets.All["bass"]);
        await using var mp3 = new PacketReader(await rig.ListenAsync(AudioCodec.Mp3));

        rig.Play(1, level: 0.5f);

        var first = MemoryMarshal.Cast<byte, float>((await mp3.NextAsync()).Packet.Payload.Span)[0];
        Assert.InRange(first, 0.1f, 0.4f); // the pre-gain of this preset is -8.4 dB
    }

    [Theory]
    [InlineData(float.NaN)]
    [InlineData(float.PositiveInfinity)]
    public async Task A_broken_sample_does_not_reach_the_encoder_nor_stay_in_the_equalizer(float broken)
    {
        using var rig = new AudioRig(new FakeEncoderFactory());
        rig.Eq.Set(EqPresets.All["bass"]);
        await using var mp3 = new PacketReader(await rig.ListenAsync(AudioCodec.Mp3));

        rig.Play(1, level: 0.5f);
        rig.Play(1, level: broken);
        rig.Play(1, level: 0.5f);

        foreach (var (packet, _, _) in await mp3.NextAsync(3))
            Assert.All(MemoryMarshal.Cast<byte, float>(packet.Payload.Span).ToArray(), sample => Assert.True(float.IsFinite(sample)));
    }

    [Fact]
    public async Task What_was_played_while_the_aac_encoder_started_does_not_arrive_late()
    {
        var encoders = new SlowEncoders();
        using var rig = new AudioRig(encoders);
        await using var pcm = new PacketReader(await rig.ListenAsync());
        var arriving = rig.ListenAsync(AudioCodec.Aac);
        rig.Play(50, level: 0.9f);
        await pcm.NextAsync(25);

        encoders.Release.Set();
        using var aac = await arriving;
        await AudioRig.EventuallyAsync(() =>
        {
            rig.Play(1, level: 0.5f);
            return encoders.Heard.Contains(0.5f);
        });

        Assert.InRange(encoders.Heard.Count(sample => sample == 0.9f), 0, 1); // the last block may still be on its way
    }

    [Fact]
    public async Task While_the_aac_sound_flows_there_is_no_silence_in_it()
    {
        var encoders = new AdtsEncoders();
        using var rig = new AudioRig(encoders);
        await using var reader = new PacketReader(await rig.ListenAsync(AudioCodec.Aac));
        await WarmUpAsync(rig, encoders);
        rig.Play(10);
        await PlayedAsync(reader, 1);

        for (var i = 0; i < 30; i++)
        {
            rig.Play(10); // 100 ms, more than four frames
            Assert.All(await reader.NextAsync(4), delivery => Assert.False(delivery.Packet.Silence));
        }
    }

    [Fact]
    public async Task The_mp3_lasts_as_long_as_the_time_whatever_the_pauses()
    {
        using var rig = new AudioRig(new FakeEncoderFactory());
        await using var mp3 = new PacketReader(await rig.ListenAsync(AudioCodec.Mp3));
        var start = rig.Time.GetTimestamp();
        foreach (var pause in new[] { 90, 330, 540 })
        {
            rig.Play(5, level: 0.5f);
            rig.Quiet(pause);
        }
        rig.Play(1, level: 0.9f);

        var frames = 0;
        for (var last = 0f; last != 0.9f;)
        {
            var samples = MemoryMarshal.Cast<byte, float>((await mp3.NextAsync()).Packet.Payload.Span).ToArray();
            frames += samples.Length / 2;
            last = samples[^1];
        }
        Assert.InRange(frames / 48000.0 - rig.Time.GetElapsedTime(start).TotalSeconds, -0.02, 0.02);
    }
}
