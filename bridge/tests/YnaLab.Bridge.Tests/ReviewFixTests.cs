using System.Net;
using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Audio;
using YnaLab.Bridge.Config;
using YnaLab.Bridge.History;
using YnaLab.Bridge.Media;

namespace YnaLab.Bridge.Tests;

/// <summary>Regressions for the final review's Important findings.</summary>
public class ReviewFixTests
{
    private static EqState NewEq() => new(new ConfigStore(Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json")), TimeProvider.System, NullLogger<EqState>.Instance);

    private sealed class FlakyEncoderFactory(int failures) : IEncoderFactory
    {
        private int _left = failures;
        public IAudioEncoder Start(AudioCodec codec, int inputRate, int outputRate, Action<ReadOnlyMemory<byte>> output) =>
            _left-- > 0 ? throw new InvalidOperationException("ffmpeg mancante") : new FakeEncoder(output);
    }

    private sealed class FlakySource(int failures) : IPcmSource
    {
        private int _left = failures;
        public event Action<PcmBlock>? Data { add { } remove { } }
        public event Action<Exception?>? Interrupted { add { } remove { } }
        public PcmFormat Start() => _left-- > 0 ? throw new InvalidOperationException("dispositivo occupato") : new PcmFormat(48000, 2);
        public void Stop() { }
    }

    private static AudioBroadcaster NewBroadcaster(IPcmSource source, IEncoderFactory encoders, IKeepAwake awake, TimeProvider time) =>
        new(source, encoders, awake, NewEq(), new AudioTests.NoEvents(), time, NullLogger<AudioBroadcaster>.Instance);

    private static async Task<bool> GetsDataAsync(AudioBroadcaster b)
    {
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(3));
        var e = b.Subscribe(cts.Token).GetAsyncEnumerator(cts.Token);
        try { return await e.MoveNextAsync().AsTask().WaitAsync(TimeSpan.FromSeconds(1)); }
        finally { cts.Cancel(); try { await e.DisposeAsync(); } catch { } }
    }

    [Fact]
    public async Task Encoder_failure_on_start_leaves_broadcaster_usable()
    {
        var awake = new FakeKeepAwake();
        var b = NewBroadcaster(new FakePcmSource(), new FlakyEncoderFactory(1), awake, TimeProvider.System);

        await Assert.ThrowsAsync<AudioUnavailableException>(() => GetsDataAsync(b));
        Assert.False(b.IsStreaming);
        Assert.Equal(0, awake.Held);

        Assert.True(await GetsDataAsync(b));
    }

    [Fact]
    public async Task Source_failure_on_start_leaves_broadcaster_usable()
    {
        var awake = new FakeKeepAwake();
        var b = NewBroadcaster(new FlakySource(1), new FakeEncoderFactory(), awake, TimeProvider.System);

        await Assert.ThrowsAsync<AudioUnavailableException>(() => GetsDataAsync(b));
        Assert.False(b.IsStreaming);
        Assert.Equal(0, awake.Held);

        Assert.True(await GetsDataAsync(b));
    }

    /// <summary>Like ffmpeg's pipes: Write only returns once the MP3 it produced has been handed out on another thread.</summary>
    private sealed class BackpressureEncoder(Action<ReadOnlyMemory<byte>> output) : IAudioEncoder
    {
        public void Write(ReadOnlySpan<float> samples)
        {
            var data = MemoryMarshal.AsBytes(samples).ToArray();
            var t = new Thread(() => output(data));
            t.Start();
            t.Join();
        }
        public void Dispose() { }
    }

    private sealed class BackpressureFactory : IEncoderFactory
    {
        public IAudioEncoder Start(AudioCodec codec, int inputRate, int outputRate, Action<ReadOnlyMemory<byte>> output) => new BackpressureEncoder(output);
    }

    [Fact]
    public async Task Encoder_output_on_another_thread_does_not_deadlock()
    {
        var source = new FakePcmSource();
        var b = NewBroadcaster(source, new BackpressureFactory(), new FakeKeepAwake(), new FakeTimeProvider());
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        var e = b.Subscribe(cts.Token).GetAsyncEnumerator(cts.Token);
        var first = e.MoveNextAsync().AsTask();
        await Task.Delay(50);

        var emit = Task.Run(() => source.Emit(new byte[64]));

        Assert.True(await first.WaitAsync(TimeSpan.FromSeconds(2)));
        await emit.WaitAsync(TimeSpan.FromSeconds(2));
        cts.Cancel();
        try { await e.DisposeAsync(); } catch { }
    }

    [Fact]
    public void Non_string_timestamp_does_not_break_history()
    {
        var lines = new[]
        {
            """{"type":"user","message":{"role":"user","content":"ciao"},"timestamp":null}""",
            """{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"ok"}]},"timestamp":12345}""",
        };
        var d = SessionParser.Parse("abc", lines)!;
        Assert.Equal(2, d.Messages.Count);
    }

    [Theory]
    [InlineData("Episodio 3", "", "Chrome", false)]
    [InlineData("Diretta", null, "MSEdge", false)]
    [InlineData("Advertisement", "", "Chrome", true)]
    [InlineData("Brano", "Spotify", "Chrome", true)]
    [InlineData("Qualcosa", "", "Spotify.exe", true)]
    [InlineData("Midnight Drive", "Night Owls", "Spotify.exe", false)]
    public void Missing_artist_means_ad_only_in_spotify(string title, string? artist, string app, bool ad) =>
        Assert.Equal(ad, AdDetector.IsAd(title, artist, app));

    [Theory]
    [InlineData("evil.example.com", HttpStatusCode.Forbidden)]
    [InlineData("127.0.0.1.nip.io", HttpStatusCode.Forbidden)]
    [InlineData("192.168.1.20:8765", HttpStatusCode.OK)]
    [InlineData("localhost:8765", HttpStatusCode.OK)]
    [InlineData("pc-luca", HttpStatusCode.OK)]
    [InlineData("pc-luca.tail1234.ts.net", HttpStatusCode.OK)]
    [InlineData("[fd7a:115c:a1e0::1]:8765", HttpStatusCode.OK)]
    public async Task Host_header_blocks_dns_rebinding(string host, HttpStatusCode expected)
    {
        using var app = new TestApp();
        var req = new HttpRequestMessage(HttpMethod.Get, "/health");
        req.Headers.Host = host;
        Assert.Equal(expected, (await app.CreateClient().SendAsync(req)).StatusCode);
    }

    [Fact]
    public async Task Pairing_page_needs_a_localhost_host()
    {
        using var app = new TestApp();
        var req = new HttpRequestMessage(HttpMethod.Get, "/pairing");
        req.Headers.Host = "pc-luca";
        Assert.Equal(HttpStatusCode.Forbidden, (await app.CreateClient().SendAsync(req)).StatusCode);
    }
}
