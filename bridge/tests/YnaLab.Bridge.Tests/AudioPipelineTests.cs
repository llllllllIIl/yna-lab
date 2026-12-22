using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Audio;

namespace YnaLab.Bridge.Tests;

/// <summary>Start, stop, change of device, slow and dead listeners.</summary>
public class AudioPipelineTests
{
    /// <summary>Like WASAPI: a thread of its own delivers blocks without pause, and Stop returns only when it has ended.</summary>
    private sealed class JoiningSource(TimeProvider time) : IPcmSource
    {
        private static readonly PcmFormat Format = new(48000, 2);
        private Thread? _capture;
        private volatile bool _stop;
        private int _open;
        public int Starts, Stops;
        public bool Overlapped;
        public event Action<PcmBlock>? Data;
        public event Action<Exception?>? Interrupted;

        public PcmFormat Start()
        {
            if (Interlocked.Increment(ref _open) != 1) Overlapped = true;
            Interlocked.Increment(ref Starts);
            _stop = false;
            _capture = new Thread(() =>
            {
                var samples = Enumerable.Repeat(0.5f, 960).ToArray();
                while (!_stop) { Data?.Invoke(new PcmBlock(Format, time.GetTimestamp(), samples)); Thread.Sleep(1); }
            }) { IsBackground = true };
            _capture.Start();
            return Format;
        }

        public void Stop()
        {
            if (_capture is null) return;
            _stop = true;
            _capture.Join();
            _capture = null;
            Interlocked.Increment(ref Stops);
            Interlocked.Decrement(ref _open);
        }

        public void Interrupt() => Interrupted?.Invoke(null);
    }

    /// <summary>The callback has already begun when Stop is called, and Stop waits for it: this froze the audio of version 1.</summary>
    private sealed class CallbackDuringStop : IPcmSource
    {
        private readonly ManualResetEventSlim _stopping = new();
        private Thread? _callback;
        public int Stops;
        public event Action<PcmBlock>? Data;
        public event Action<Exception?>? Interrupted { add { } remove { } }

        public PcmFormat Start()
        {
            var handler = Data!;
            var format = new PcmFormat(48000, 2);
            _callback = new Thread(() => { _stopping.Wait(); handler(new PcmBlock(format, 0, new float[960])); }) { IsBackground = true };
            _callback.Start();
            return format;
        }

        public void Stop()
        {
            _stopping.Set();
            _callback!.Join();
            Stops++;
        }
    }

    [Theory]
    [InlineData(AudioCodec.Pcm16)]
    [InlineData(AudioCodec.Mp3)]
    public async Task Stopping_while_the_capture_callback_runs_does_not_deadlock(AudioCodec codec)
    {
        var source = new CallbackDuringStop();
        var rig = new AudioRig(new FakeEncoderFactory(), source);
        (await rig.ListenAsync(codec)).Dispose();

        await Task.Run(() => rig.Time.Advance(AudioBroadcaster.Grace)).WaitAsync(AudioRig.Patience);

        await AudioRig.EventuallyAsync(() => rig.Awake.Held == 0);
        Assert.Equal(1, source.Stops);
    }

    private sealed class SlowToStop : IPcmSource
    {
        public readonly ManualResetEventSlim Release = new();
        public readonly TaskCompletionSource Stopping = new();
        public int Starts;
        public event Action<PcmBlock>? Data;
        public event Action<Exception?>? Interrupted { add { } remove { } }
        public PcmFormat Start() { Starts++; return new PcmFormat(48000, 2); }
        public void Stop() { Stopping.TrySetResult(); Release.Wait(); }
        public void Emit(long at) => Data?.Invoke(new PcmBlock(new PcmFormat(48000, 2), at, Enumerable.Repeat(0.5f, 1920).ToArray()));
    }

    [Fact]
    public async Task A_listener_who_arrives_while_stopping_gets_the_sound()
    {
        var source = new SlowToStop();
        var rig = new AudioRig(source: source);
        (await rig.ListenAsync()).Dispose();
        var closing = Task.Run(() => rig.Time.Advance(AudioBroadcaster.Grace));
        await source.Stopping.Task.WaitAsync(AudioRig.Patience);

        var arriving = rig.ListenAsync();
        Assert.False(arriving.IsCompleted);
        source.Release.Set();
        await closing.WaitAsync(AudioRig.Patience);

        await using var reader = new PacketReader(await arriving);
        source.Emit(rig.Time.GetTimestamp());
        Assert.Equal(960, (await reader.NextAsync()).Packet.Frames);
        Assert.Equal(2, source.Starts);
        Assert.Equal(1, rig.Awake.Held);
    }

    [Fact]
    public async Task Events_that_arrive_while_a_slow_device_opens_cause_one_restart()
    {
        using var rig = new AudioRig();
        using var opened = rig.Source.StartGate = new ManualResetEventSlim();
        var arriving = Task.Run(() => rig.ListenAsync());
        await AudioRig.EventuallyAsync(() => rig.Source.Starts == 1);

        for (var i = 0; i < 10; i++)
        {
            rig.Source.Interrupt(null);
            rig.Time.Advance(AudioBroadcaster.RestartDelay);
        }
        opened.Set();

        using var listener = await arriving;
        (await rig.ListenAsync()).Dispose(); // its turn comes after theirs
        Assert.Equal(2, rig.Source.Starts);
    }

    [Fact]
    public async Task Closing_the_bridge_while_the_device_opens_leaves_nothing_running()
    {
        var rig = new AudioRig();
        using var opened = rig.Source.StartGate = new ManualResetEventSlim();
        var arriving = Task.Run(() => rig.ListenAsync());
        await AudioRig.EventuallyAsync(() => rig.Source.Starts == 1);

        var closing = Task.Run(rig.Dispose);
        await Task.WhenAny(closing, Task.Delay(100)); // it must not go away before the device is open
        opened.Set();
        await Task.WhenAll(arriving, closing).WaitAsync(AudioRig.Patience);

        Assert.Equal((1, 1, 0), (rig.Source.Starts, rig.Source.Stops, rig.Awake.Held));
        await Task.Run(rig.Dispose).WaitAsync(AudioRig.Patience); // the container does it twice: the broadcaster is registered under two types
    }

    [Fact]
    public async Task A_sound_card_that_fails_while_closing_is_opened_again_later()
    {
        using var rig = new AudioRig();
        (await rig.ListenAsync()).Dispose();
        rig.Source.StopError = new InvalidOperationException("device removed");

        rig.Quiet(10_000); // on a timer: an exception here would end the bridge
        await AudioRig.EventuallyAsync(() => rig.Awake.Held == 0);

        await using var reader = new PacketReader(await rig.ListenAsync());
        rig.Play(2);
        Assert.False((await reader.NextAsync()).Packet.Silence);
    }

    [Fact]
    public async Task A_storm_of_listeners_and_device_changes_leaves_nothing_behind()
    {
        var time = new FakeTimeProvider();
        var source = new JoiningSource(time);
        var rig = new AudioRig(new FakeEncoderFactory(), source, time);
        using var over = new CancellationTokenSource();
        var clock = Task.Run(async () =>
        {
            var random = new Random(1);
            while (!over.IsCancellationRequested)
            {
                rig.Time.Advance(TimeSpan.FromMilliseconds(random.Next(1, 4000)));
                if (random.Next(10) == 0) source.Interrupt();
                await Task.Delay(1); // the other tests need the processor too
            }
        });

        await Task.WhenAll(Enumerable.Range(0, 24).Select(n => Task.Run(async () =>
        {
            var random = new Random(n);
            for (var i = 0; i < 25; i++)
            {
                await using var reader = new PacketReader(await rig.ListenAsync((AudioCodec)random.Next(3)));
                if (random.Next(3) > 0) await reader.NextAsync(random.Next(1, 4));
            }
        }))).WaitAsync(TimeSpan.FromMinutes(3));
        over.Cancel();
        await clock;

        rig.Time.Advance(AudioBroadcaster.Grace);
        await AudioRig.EventuallyAsync(() => rig.Awake.Held == 0 && source.Starts == source.Stops);
        Assert.False(source.Overlapped);
        Assert.False(rig.Broadcaster.IsStreaming);
        await using var last = new PacketReader(await rig.ListenAsync());
        await last.NextAsync();
        rig.Dispose();
    }

    [Fact]
    public async Task A_listener_who_does_not_read_loses_only_its_own_packets()
    {
        using var rig = new AudioRig();
        await using var slow = new PacketReader(await rig.ListenAsync());
        await using var quick = new PacketReader(await rig.ListenAsync());

        for (uint i = 0; i < 100; i++)
        {
            rig.Play(2);
            var packet = await quick.NextAsync();
            Assert.Equal((i, false), (packet.Number, packet.Lost));
        }

        var late = await slow.NextAsync(50);
        Assert.Equal(50u, late[0].Number); // the oldest half is gone, the present is there
        Assert.Equal(99u, late[^1].Number);
        Assert.True(late[0].Lost);
        Assert.All(late.Skip(1), p => Assert.False(p.Lost));
        Assert.Equal(1, rig.Source.Starts);
    }

    [Fact]
    public async Task The_capture_stops_ten_seconds_after_the_last_listener()
    {
        using var rig = new AudioRig();
        var first = await rig.ListenAsync();
        var second = await rig.ListenAsync();
        Assert.True(rig.Broadcaster.IsStreaming);
        first.Dispose();
        rig.Quiet(20_000);
        second.Dispose();
        Assert.False(rig.Broadcaster.IsStreaming);
        rig.Quiet(9_000);
        (await rig.ListenAsync()).Dispose(); // the ten seconds start again
        rig.Quiet(9_990);
        Assert.Equal((0, 1), (rig.Source.Stops, rig.Awake.Held));

        rig.Quiet(10);

        Assert.Equal((1, 1, 0), (rig.Source.Starts, rig.Source.Stops, rig.Awake.Held));
    }

    [Fact]
    public async Task A_change_of_device_restarts_the_capture_and_sends_the_new_format()
    {
        using var rig = new AudioRig();
        await using var reader = new PacketReader(await rig.ListenAsync());
        rig.Play(3);
        Assert.Equal(new AudioFormat(AudioCodec.Pcm16, 48000, 960), (await reader.NextAsync()).Packet.Format);

        rig.Source.Format = new PcmFormat(44100, 2);
        rig.Source.Interrupt(new InvalidOperationException("device removed"));
        rig.Source.Interrupt(null);
        rig.Quiet(200);
        rig.Source.Interrupt(null);
        rig.Quiet(290);
        Assert.Equal(1, rig.Source.Starts); // several events in a row are one change
        rig.Quiet(10);
        Assert.Equal((2, 1, 1), (rig.Source.Starts, rig.Source.Stops, rig.Awake.Held));

        // Ten milliseconds of the old device were waiting for a full packet: they are not mixed with the new one.
        var rest = await reader.NextAsync();
        Assert.Equal((480, 48000, false), (rest.Packet.Frames, rest.Packet.Format.SampleRate, rest.Packet.Silence));
        rig.Play(2);
        AudioListener.Delivery next;
        do next = await reader.NextAsync(); while (next.Packet.Silence);
        Assert.Equal(new AudioFormat(AudioCodec.Pcm16, 44100, 882), next.Packet.Format);
        Assert.True(next.Lost);
        Assert.Empty(rig.Events.Messages);
    }

    [Fact]
    public async Task When_the_capture_cannot_start_again_the_listeners_hear_silence_then_the_reason()
    {
        using var rig = new AudioRig();
        await using var reader = new PacketReader(await rig.ListenAsync());
        rig.Play(2);
        await reader.NextAsync();

        rig.Source.StartError = new InvalidOperationException("no device");
        rig.Source.Interrupt(new InvalidOperationException("device removed"));
        rig.Quiet(3_000);
        Assert.True((await reader.NextAsync()).Packet.Silence);
        Assert.Empty(rig.Events.Messages);
        rig.Quiet(1_000);

        Assert.Equal("Non riesco a catturare l'audio del PC.", await reader.EndAsync());
        Assert.Equal("""{"type":"notice","code":"audio","text":"Non riesco a catturare l'audio del PC."}""",
            Assert.Single(rig.Events.Messages).Replace("\\u0027", "'"));
        Assert.Equal(0, rig.Awake.Held);

        // The phone tries again and again: same answer, no other notice.
        for (var i = 0; i < 5; i++) await Assert.ThrowsAsync<AudioUnavailableException>(() => rig.ListenAsync());
        Assert.Single(rig.Events.Messages);
        Assert.False(rig.Broadcaster.IsStreaming);

        // It works again for a while: the next failure is news.
        rig.Source.StartError = null;
        var again = await rig.ListenAsync();
        rig.Quiet(11_000);
        again.Dispose();
        rig.Quiet(10_000);
        rig.Source.StartError = new InvalidOperationException("no device");
        await Assert.ThrowsAsync<AudioUnavailableException>(() => rig.ListenAsync());
        Assert.Equal(2, rig.Events.Messages.Length);
    }

    [Fact]
    public async Task A_capture_that_dies_as_soon_as_it_starts_is_not_restarted_for_ever()
    {
        using var rig = new AudioRig();
        await using var reader = new PacketReader(await rig.ListenAsync());

        for (var i = 0; i < 20; i++)
        {
            rig.Source.Interrupt(new InvalidOperationException("broken driver"));
            rig.Quiet(300);
        }

        await reader.EndAsync();
        Assert.Equal(4, rig.Source.Starts);
        Assert.Single(rig.Events.Messages);
        Assert.Equal(0, rig.Awake.Held);
    }

    [Fact]
    public async Task Changing_device_again_and_again_is_not_a_failure()
    {
        using var rig = new AudioRig();
        await using var reader = new PacketReader(await rig.ListenAsync());

        for (var i = 0; i < 12; i++)
        {
            rig.Source.Interrupt(null);
            rig.Quiet(400);
        }

        Assert.Equal(13, rig.Source.Starts);
        Assert.Equal(1, rig.Awake.Held);
    }
}
