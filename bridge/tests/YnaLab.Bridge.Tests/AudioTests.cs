using System.Net;
using System.Net.Http.Json;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Audio;
using YnaLab.Bridge.Config;
using YnaLab.Bridge.Events;

namespace YnaLab.Bridge.Tests;

public sealed class FakePcmSource : IPcmSource
{
    public PcmFormat Format = new(48000, 2);
    public int Starts, Stops;
    public Exception? StartError, StopError;

    /// <summary>When set, Start returns only after the test has opened it.</summary>
    public ManualResetEventSlim? StartGate;

    public event Action<PcmBlock>? Data;
    public event Action<Exception?>? Interrupted;

    public PcmFormat Start()
    {
        Starts++;
        StartGate?.Wait();
        return StartError is null ? Format : throw StartError;
    }

    public void Stop()
    {
        Stops++;
        if (StopError is not null) throw StopError;
    }

    public void Emit(byte[] pcm) => Emit(MemoryMarshal.Cast<byte, float>(pcm), 0);
    public void Emit(ReadOnlySpan<float> samples, long capturedAt) => Data?.Invoke(new PcmBlock(Format, capturedAt, samples));
    public void Interrupt(Exception? error) => Interrupted?.Invoke(error);
}

public sealed class FakeEncoderFactory : IEncoderFactory
{
    public int StartCount;
    public FakeEncoder? Last;
    public IAudioEncoder Start(AudioCodec codec, int inputRate, int outputRate, Action<ReadOnlyMemory<byte>> output)
    {
        StartCount++;
        return Last = new FakeEncoder(output);
    }
}

/// <summary>Echoes every PCM block back as "MP3" so tests can see what reached the encoder.</summary>
public sealed class FakeEncoder(Action<ReadOnlyMemory<byte>> output) : IAudioEncoder
{
    public bool Disposed;
    public void Write(ReadOnlySpan<float> samples) => output(MemoryMarshal.AsBytes(samples).ToArray());
    public void Dispose() => Disposed = true;
}

public sealed class FakeKeepAwake : IKeepAwake
{
    public int Held;
    public void Acquire() => Held++;
    public void Release() => Held--;
}

public static class AudioTestExtensions
{
    /// <summary>The MP3 of app 1.0 as a plain sequence of blocks.</summary>
    public static async IAsyncEnumerable<ReadOnlyMemory<byte>> Subscribe(this AudioBroadcaster broadcaster, [EnumeratorCancellation] CancellationToken ct)
    {
        using var listener = await broadcaster.ListenAsync(AudioCodec.Mp3, ct);
        await foreach (var piece in listener.ReadAsync(ct)) yield return piece.Packet.Payload;
    }
}

public class AudioTests
{
    private static AudioBroadcaster NewBroadcaster(IPcmSource source, IEncoderFactory encoders, IKeepAwake awake, TimeProvider time) =>
        new(source, encoders, awake, NewEq(), new NoEvents(), time, NullLogger<AudioBroadcaster>.Instance);

    internal sealed class NoEvents : IEventBus
    {
        public void Publish(object message) { }
        public int Listeners => 0;
        public bool IsWatched(string topic) => false;
        public event Action<int>? Connected { add { } remove { } }
    }

    private static EqState NewEq() => new(new ConfigStore(Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json")), TimeProvider.System, NullLogger<EqState>.Instance);

    [Fact]
    public void Silence_filler_fills_gap()
    {
        var filler = new SilenceFiller(48000, 2);
        var bytes = filler.Fill(TimeSpan.FromMilliseconds(200));
        Assert.Equal(76800, bytes.Length);
        Assert.All(bytes, b => Assert.Equal(0, b));
        Assert.Empty(filler.Fill(TimeSpan.FromMilliseconds(50)));
        Assert.Equal(384000, filler.Fill(TimeSpan.FromSeconds(5)).Length);
    }

    [Fact]
    public async Task Silent_source_still_produces_stream()
    {
        var broadcaster = NewBroadcaster(new FakePcmSource(), new FakeEncoderFactory(), new FakeKeepAwake(), TimeProvider.System);
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(3));

        await using var e = broadcaster.Subscribe(cts.Token).GetAsyncEnumerator(cts.Token);
        var gotData = await e.MoveNextAsync().AsTask().WaitAsync(TimeSpan.FromMilliseconds(500));

        Assert.True(gotData);
        Assert.True(e.Current.Length > 0);
    }

    [Fact]
    public async Task Pcm_from_source_reaches_subscriber()
    {
        var source = new FakePcmSource();
        var broadcaster = NewBroadcaster(source, new FakeEncoderFactory(), new FakeKeepAwake(), new FakeTimeProvider());
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(3));
        await using var e = broadcaster.Subscribe(cts.Token).GetAsyncEnumerator(cts.Token);
        var first = e.MoveNextAsync();
        await Task.Delay(50);

        var pcm = MemoryMarshal.AsBytes(new float[] { 0.5f, -0.5f, 0.25f, -0.25f }.AsSpan()).ToArray();
        source.Emit(pcm);

        Assert.True(await first.AsTask().WaitAsync(TimeSpan.FromSeconds(1)));
        Assert.Equal(pcm, e.Current.ToArray());
    }

    [Fact]
    public async Task Two_subscribers_share_one_encoder()
    {
        var factory = new FakeEncoderFactory();
        var broadcaster = NewBroadcaster(new FakePcmSource(), factory, new FakeKeepAwake(), new FakeTimeProvider());
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(3));

        var a = broadcaster.Subscribe(cts.Token).GetAsyncEnumerator(cts.Token);
        var b = broadcaster.Subscribe(cts.Token).GetAsyncEnumerator(cts.Token);
        var pa = a.MoveNextAsync().AsTask();
        var pb = b.MoveNextAsync().AsTask();
        await Task.Delay(100);

        Assert.Equal(1, factory.StartCount);
        Assert.True(broadcaster.IsStreaming);

        cts.Cancel(); // an async iterator cannot be disposed while a MoveNext is pending
        await Task.WhenAll(pa, pb).ContinueWith(_ => { });
        await a.DisposeAsync();
        await b.DisposeAsync();
    }

    [Fact]
    public async Task Last_unsubscribe_stops_after_grace_and_releases_keepawake()
    {
        var time = new FakeTimeProvider();
        var source = new FakePcmSource();
        var factory = new FakeEncoderFactory();
        var awake = new FakeKeepAwake();
        var broadcaster = NewBroadcaster(source, factory, awake, time);

        using (var cts = new CancellationTokenSource())
        {
            var e = broadcaster.Subscribe(cts.Token).GetAsyncEnumerator(cts.Token);
            var pending = e.MoveNextAsync();
            await Task.Delay(50);
            Assert.Equal(1, awake.Held);
            cts.Cancel();
            try { await pending; } catch (OperationCanceledException) { }
            await e.DisposeAsync();
        }

        time.Advance(TimeSpan.FromSeconds(9));
        Assert.Equal(0, source.Stops);
        time.Advance(TimeSpan.FromSeconds(1.5));

        Assert.Equal(1, source.Stops);
        Assert.True(factory.Last!.Disposed);
        Assert.Equal(0, awake.Held);
        Assert.False(broadcaster.IsStreaming);
    }

    private static float[] Sine(double freq, int sampleRate, int frames)
    {
        var samples = new float[frames * 2];
        for (var i = 0; i < frames; i++)
        {
            var v = (float)(0.1 * Math.Sin(2 * Math.PI * freq * i / sampleRate));
            samples[2 * i] = v;
            samples[2 * i + 1] = v;
        }
        return samples;
    }

    [Fact]
    public void Flat_eq_leaves_signal_unchanged()
    {
        var eq = new SmoothEqualizer(48000, 2, EqPresets.Flat.GainsDb);
        var original = Sine(1000, 48000, 4800);
        var copy = (float[])original.Clone();

        eq.Process(copy);

        Assert.Equal(original, copy);
    }

    [Fact]
    public void Presets_have_ten_bands_within_range()
    {
        foreach (var p in EqPresets.All.Values)
        {
            Assert.Equal(10, p.GainsDb.Length);
            Assert.All(p.GainsDb, g => Assert.InRange(g, -12, 12));
        }
        Assert.Equal(["flat", "bass", "vocal", "treble"], EqPresets.All.Keys);
    }

    [Fact]
    public async Task Eq_endpoint_roundtrip_and_validation()
    {
        var time = new FakeTimeProvider();
        using var app = new TestApp(s => s.AddSingleton<TimeProvider>(time));
        var client = app.CreateAuthorizedClient();
        var initial = await client.GetFromJsonAsync<JsonElement>("/audio/eq");
        Assert.Equal("flat", initial.GetProperty("preset").GetString());

        var bass = EqPresets.All["bass"];
        Assert.Equal(HttpStatusCode.NoContent, (await client.PostAsJsonAsync("/audio/eq", new { gainsDb = bass.GainsDb, preset = "bass" })).StatusCode);
        var after = await client.GetFromJsonAsync<JsonElement>("/audio/eq");
        Assert.Equal(6, after.GetProperty("gainsDb")[0].GetSingle());
        time.Advance(EqState.SaveDelay);
        Assert.Equal("bass", app.Services.GetRequiredService<ConfigStore>().Load().EqPreset);

        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsJsonAsync("/audio/eq", new { gainsDb = new float[9], preset = "x" })).StatusCode);
        var tooHigh = new float[10];
        tooHigh[0] = 13;
        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsJsonAsync("/audio/eq", new { gainsDb = tooHigh, preset = "x" })).StatusCode);
    }

    [Fact]
    public async Task Stream_endpoint_serves_audio_mpeg_and_status_reports_streaming()
    {
        using var app = new TestApp(s =>
        {
            s.AddSingleton<IPcmSource>(new FakePcmSource());
            s.AddSingleton<IEncoderFactory>(new FakeEncoderFactory());
            s.AddSingleton<IKeepAwake>(new FakeKeepAwake());
        });
        var token = await app.PairAsync();
        var client = app.CreateClient();

        using var res = await client.GetAsync($"/audio/stream.mp3?token={token}", HttpCompletionOption.ResponseHeadersRead);
        Assert.Equal("audio/mpeg", res.Content.Headers.ContentType!.MediaType);
        await using var body = await res.Content.ReadAsStreamAsync();
        var buffer = new byte[16];
        Assert.True(await body.ReadAsync(buffer).AsTask().WaitAsync(TimeSpan.FromSeconds(2)) > 0);

        var status = await client.GetFromJsonAsync<JsonElement>($"/status?token={token}");
        Assert.True(status.GetProperty("streaming").GetBoolean());
    }
}
