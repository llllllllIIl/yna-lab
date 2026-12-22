using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Audio;
using YnaLab.Bridge.Common;
using YnaLab.Bridge.Config;
using YnaLab.Bridge.Events;

namespace YnaLab.Bridge.Tests;

/// <summary>An audio pipeline with a sound card, encoders and a clock in the hands of the test.</summary>
internal sealed class AudioRig : IDisposable
{
    /// <summary>Only a stuck pipeline waits this long: no test measures how fast the PC is.</summary>
    public static readonly TimeSpan Patience = TimeSpan.FromSeconds(60);

    public readonly FakeTimeProvider Time;
    public readonly FakePcmSource Source = new();
    public readonly FakeKeepAwake Awake = new();
    public readonly RecordedEvents Events = new();
    public readonly EqState Eq;
    public readonly AudioBroadcaster Broadcaster;
    private long _position;

    public AudioRig(IEncoderFactory? encoders = null, IPcmSource? source = null, FakeTimeProvider? time = null)
    {
        Time = time ?? new FakeTimeProvider();
        Eq = new EqState(new ConfigStore(Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json")), Time, NullLogger<EqState>.Instance);
        Broadcaster = new AudioBroadcaster(source ?? Source, encoders ?? new NoEncoders(), Awake, Eq, Events, Time, NullLogger<AudioBroadcaster>.Instance);
    }

    public Task<AudioListener> ListenAsync(AudioCodec codec = AudioCodec.Pcm16) =>
        Broadcaster.ListenAsync(codec, CancellationToken.None).WaitAsync(Patience);

    /// <summary>Plays blocks of 10 ms, one after the other, each delivered when it ends. The samples count up: 1, 2, 3...</summary>
    public void Play(int blocks, float? level = null)
    {
        for (var i = 0; i < blocks; i++)
        {
            var frames = Source.Format.SampleRate / 100;
            var samples = new float[frames * Source.Format.Channels];
            for (var s = 0; s < samples.Length; s++) samples[s] = level ?? (_position++ % 30000 + 1) / 32768f;
            var start = Time.GetTimestamp();
            Time.Advance(TimeSpan.FromMilliseconds(10));
            Source.Emit(samples, start);
        }
    }

    /// <summary>Time passes and the sound card says nothing, as it does when no program plays.</summary>
    public void Quiet(int milliseconds)
    {
        for (var i = 0; i < milliseconds; i += 10) Time.Advance(TimeSpan.FromMilliseconds(10));
    }

    public void Dispose() => Broadcaster.Dispose();

    public static short[] Samples(AudioPacket packet) => MemoryMarshal.Cast<byte, short>(packet.Payload.Span).ToArray();

    public static async Task EventuallyAsync(Func<bool> condition)
    {
        using var limit = new CancellationTokenSource(Patience);
        while (!condition()) await Task.Delay(5, limit.Token);
    }

    private sealed class NoEncoders : IEncoderFactory
    {
        public IAudioEncoder Start(AudioCodec codec, int inputRate, int outputRate, Action<ReadOnlyMemory<byte>> output) =>
            throw new InvalidOperationException("No encoder is needed here.");
    }

    public sealed class RecordedEvents : IEventBus
    {
        private readonly List<string> _messages = [];
        public string[] Messages { get { lock (_messages) return [.. _messages]; } }
        public void Publish(object message) { lock (_messages) _messages.Add(JsonSerializer.Serialize(message, BridgeJson.Options)); }
        public int Listeners => 0;
        public bool IsWatched(string topic) => false;
        public event Action<int>? Connected { add { } remove { } }
    }
}

/// <summary>Reads one listener packet by packet.</summary>
internal sealed class PacketReader(AudioListener listener) : IAsyncDisposable
{
    private readonly IAsyncEnumerator<AudioListener.Delivery> _packets = listener.ReadAsync(CancellationToken.None).GetAsyncEnumerator();

    public async Task<AudioListener.Delivery> NextAsync()
    {
        Assert.True(await _packets.MoveNextAsync().AsTask().WaitAsync(AudioRig.Patience), "The stream has ended.");
        return _packets.Current;
    }

    public async Task<List<AudioListener.Delivery>> NextAsync(int count)
    {
        var all = new List<AudioListener.Delivery>();
        while (all.Count < count) all.Add(await NextAsync());
        return all;
    }

    /// <summary>Skips what is left and returns why the stream ended.</summary>
    public async Task<string> EndAsync()
    {
        var error = await Assert.ThrowsAsync<AudioUnavailableException>(async () => { while (true) await NextAsync(); });
        return error.Message;
    }

    public async ValueTask DisposeAsync()
    {
        listener.Dispose();
        await _packets.DisposeAsync();
    }
}
