using System.Buffers.Binary;
using System.Net;
using System.Net.Http.Json;
using System.Net.WebSockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Audio;
using YnaLab.Bridge.Events;

namespace YnaLab.Bridge.Tests;

/// <summary>GET /ws/audio and the MP3 route, as the phone sees them.</summary>
public class AudioSocketTests
{
    private const int Patience = 60_000;

    private sealed class Pc : IDisposable
    {
        public readonly FakeTimeProvider Time = new();
        public readonly FakePcmSource Source = new() { Format = new PcmFormat(44100, 2) };
        public readonly AudioRig.RecordedEvents Events = new();
        public readonly TestApp App;

        public Pc(IEncoderFactory? encoders = null) => App = new TestApp(s =>
        {
            s.AddSingleton<TimeProvider>(Time);
            s.AddSingleton<IPcmSource>(Source);
            s.AddSingleton(encoders ?? new FakeEncoderFactory());
            s.AddSingleton<IKeepAwake>(new FakeKeepAwake());
            s.AddSingleton<IEventBus>(Events);
        });

        public AudioBroadcaster Audio => App.Services.GetRequiredService<AudioBroadcaster>();

        public void Play(params float[] frames)
        {
            var start = Time.GetTimestamp();
            Time.Advance(TimeSpan.FromSeconds(frames.Length / 2.0 / Source.Format.SampleRate));
            Source.Emit(frames, start);
        }

        public void Dispose() => App.Dispose();
    }

    private sealed record Packet(byte Version, byte Flags, ushort Frames, uint Number, long Milliseconds, byte[] Payload);

    private static async Task<Packet> ReceivePacketAsync(WsClient ws)
    {
        var (type, data) = await ws.ReceiveRawAsync(Patience);
        Assert.Equal(WebSocketMessageType.Binary, type);
        return new Packet(data[0], data[1], BinaryPrimitives.ReadUInt16LittleEndian(data.AsSpan(2)), BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(4)),
            BinaryPrimitives.ReadInt64LittleEndian(data.AsSpan(8)), data[16..]);
    }

    private static async Task<string> ReceiveTextAsync(WsClient ws)
    {
        var (type, data) = await ws.ReceiveRawAsync(Patience);
        Assert.Equal(WebSocketMessageType.Text, type);
        return Encoding.UTF8.GetString(data);
    }

    [Theory]
    [InlineData("codec=pcm16")]
    [InlineData(null)]
    public async Task Pcm_is_the_format_then_a_header_and_the_samples(string? query)
    {
        using var pc = new Pc();
        await using var ws = await WsClient.ConnectAsync(pc.App, "/ws/audio", query);
        Assert.Equal("""{"type":"format","codec":"pcm16","sampleRate":44100,"channels":2,"framesPerPacket":882}""", await ReceiveTextAsync(ws));

        var samples = Enumerable.Range(0, 2 * 882 * 3).Select(i => i / 32768f).ToArray();
        pc.Play(samples[..1000]);
        pc.Play(samples[1000..]);

        for (var i = 0; i < 3; i++)
        {
            var packet = await ReceivePacketAsync(ws);
            Assert.Equal((1, 0, 882, i, 20 * i), (packet.Version, packet.Flags, packet.Frames, (int)packet.Number, (int)packet.Milliseconds));
            Assert.Equal(Enumerable.Range(i * 1764, 1764).Select(n => (short)n), MemoryMarshal.Cast<byte, short>(packet.Payload).ToArray());
        }
    }

    [Fact]
    public async Task Silence_is_a_header_alone_every_200_ms()
    {
        using var pc = new Pc();
        await using var ws = await WsClient.ConnectAsync(pc.App, "/ws/audio");
        await ReceiveTextAsync(ws);

        for (var i = 0; i < 9; i++) pc.Time.Advance(TimeSpan.FromMilliseconds(50));

        var first = await ReceivePacketAsync(ws); // at once, for who has just arrived
        Assert.Equal((2, 2205, 0u, 0L), (first.Flags, first.Frames, first.Number, first.Milliseconds));
        var second = await ReceivePacketAsync(ws);
        Assert.Equal((2, 8820, 1u, 50L), (second.Flags, second.Frames, second.Number, second.Milliseconds));
        var third = await ReceivePacketAsync(ws);
        Assert.Equal((2, 8820, 2u, 250L), (third.Flags, third.Frames, third.Number, third.Milliseconds));
        Assert.Empty(third.Payload);
    }

    [Fact]
    public async Task A_new_format_is_announced_before_its_first_packet()
    {
        using var pc = new Pc();
        await using var ws = await WsClient.ConnectAsync(pc.App, "/ws/audio", "codec=pcm16");
        await ReceiveTextAsync(ws);
        pc.Play(new float[1764]);
        await ReceivePacketAsync(ws);

        pc.Source.Format = new PcmFormat(48000, 2);
        pc.Source.Interrupt(null);
        pc.Time.Advance(AudioBroadcaster.RestartDelay);
        pc.Play(new float[1920]);

        (WebSocketMessageType Type, byte[] Data) message;
        do message = await ws.ReceiveRawAsync(Patience); while (message.Type == WebSocketMessageType.Binary); // silence meanwhile
        Assert.Equal("""{"type":"format","codec":"pcm16","sampleRate":48000,"channels":2,"framesPerPacket":960}""", Encoding.UTF8.GetString(message.Data));
        var packet = await ReceivePacketAsync(ws);
        Assert.Equal((1, 960), (packet.Flags, packet.Frames));
    }

    [Fact]
    public async Task Aac_has_its_own_format()
    {
        var encoders = new FakeEncoderFactory();
        using var pc = new Pc(encoders);
        await using var ws = await WsClient.ConnectAsync(pc.App, "/ws/audio", "codec=aac");
        Assert.Equal("""{"type":"format","codec":"aac","sampleRate":44100,"channels":2,"framesPerPacket":1024}""", await ReceiveTextAsync(ws));
        Assert.Equal(1, encoders.StartCount);
    }

    [Fact]
    public async Task Without_capture_the_phone_gets_the_reason_and_the_connection_closes()
    {
        using var pc = new Pc();
        pc.Source.StartError = new InvalidOperationException("no device");
        await using var ws = await WsClient.ConnectAsync(pc.App, "/ws/audio");

        var error = JsonDocument.Parse(await ReceiveTextAsync(ws)).RootElement;

        Assert.Equal("error", error.GetProperty("type").GetString());
        Assert.Equal("Non riesco a catturare l'audio del PC.", error.GetProperty("message").GetString());
        await Assert.ThrowsAsync<InvalidOperationException>(() => ws.ReceiveRawAsync(Patience)); // closed
        Assert.Equal(WebSocketCloseStatus.NormalClosure, ws.Socket.CloseStatus);
        Assert.Single(pc.Events.Messages);
    }

    [Fact]
    public async Task A_phone_that_leaves_is_forgotten()
    {
        using var pc = new Pc();
        var ws = await WsClient.ConnectAsync(pc.App, "/ws/audio");
        await ReceiveTextAsync(ws);
        Assert.True(pc.Audio.IsStreaming);

        await ws.Socket.CloseAsync(WebSocketCloseStatus.NormalClosure, null, CancellationToken.None).WaitAsync(AudioRig.Patience);

        await AudioRig.EventuallyAsync(() => !pc.Audio.IsStreaming);
        pc.Time.Advance(AudioBroadcaster.Grace);
        await AudioRig.EventuallyAsync(() => pc.Source.Stops == 1);
    }

    [Fact]
    public async Task Closing_the_bridge_does_not_wait_for_who_is_listening()
    {
        var encoders = new FakeEncoderFactory();
        using var pc = new Pc(encoders);
        var token = await pc.App.PairAsync();
        await using var ws = await WsClient.ConnectAsync(pc.App, "/ws/audio");
        await ReceiveTextAsync(ws);
        var mp3 = pc.App.CreateClient().GetAsync($"/audio/stream.mp3?token={token}"); // answers when the stream is over
        await AudioRig.EventuallyAsync(() => encoders.StartCount == 1);

        pc.App.Services.GetRequiredService<IHostApplicationLifetime>().StopApplication();

        var cut = await Record.ExceptionAsync(() => ws.Socket.ReceiveAsync(new byte[64], CancellationToken.None).WaitAsync(AudioRig.Patience));
        Assert.IsNotType<TimeoutException>(cut);
        await mp3.WaitAsync(AudioRig.Patience);
    }

    [Fact]
    public async Task Bad_requests_are_refused()
    {
        using var pc = new Pc();
        var refused = await Assert.ThrowsAsync<InvalidOperationException>(() => WsClient.ConnectAsync(pc.App, "/ws/audio", "codec=opus"));
        Assert.Contains("400", refused.Message);
        Assert.Equal(HttpStatusCode.BadRequest, (await pc.App.CreateAuthorizedClient().GetAsync("/ws/audio")).StatusCode);
        Assert.Equal(HttpStatusCode.Unauthorized, (await pc.App.CreateClient().GetAsync("/ws/audio?token=wrong")).StatusCode);
        Assert.Equal(0, pc.Source.Starts);
    }

    private sealed class BrokenEncoders : IEncoderFactory
    {
        public IAudioEncoder Start(AudioCodec codec, int inputRate, int outputRate, Action<ReadOnlyMemory<byte>> output) => new Encoder();

        private sealed class Encoder : IAudioEncoder
        {
            public void Write(ReadOnlySpan<float> samples) => throw new IOException("The pipe is broken.");
            public void Dispose() { }
        }
    }

    [Fact]
    public async Task The_mp3_ends_when_its_encoder_keeps_dying_so_that_the_phone_connects_again()
    {
        using var pc = new Pc(new BrokenEncoders());
        var token = await pc.App.PairAsync();
        var asked = pc.App.CreateClient().GetAsync($"/audio/stream.mp3?token={token}"); // answers when the stream is over
        await AudioRig.EventuallyAsync(() => pc.Audio.IsStreaming);

        for (var i = 0; i < 4; i++) pc.Play(new float[882]);

        using var response = await asked.WaitAsync(AudioRig.Patience);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Empty(await response.Content.ReadAsByteArrayAsync());
    }

    [Fact]
    public async Task The_mp3_answers_503_when_there_is_no_capture()
    {
        using var pc = new Pc();
        pc.Source.StartError = new InvalidOperationException("no device");
        var response = await pc.App.CreateAuthorizedClient().GetAsync("/audio/stream.mp3");

        Assert.Equal(HttpStatusCode.ServiceUnavailable, response.StatusCode);
        Assert.Equal("Non riesco a catturare l'audio del PC.", (await response.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("error").GetString());
    }

    [Fact]
    public async Task A_phone_that_stops_taking_the_mp3_is_let_go()
    {
        using var pc = new Pc();
        using var client = pc.App.CreateAuthorizedClient();
        var asked = client.GetAsync("/audio/stream.mp3", HttpCompletionOption.ResponseHeadersRead);
        await AudioRig.EventuallyAsync(() => pc.Audio.IsStreaming);
        pc.Time.Advance(TimeSpan.FromSeconds(1)); // the server of the tests answers with the first bytes
        using var response = await asked.WaitAsync(AudioRig.Patience);
        var body = await response.Content.ReadAsStreamAsync();
        var second = new byte[44100 * 8]; // the encoder of the tests gives back what it gets
        for (var i = 0; i < 8; i++)
        {
            pc.Time.Advance(TimeSpan.FromSeconds(5)); // one second of silence fills any pause
            await body.ReadExactlyAsync(second).AsTask().WaitAsync(AudioRig.Patience);
        }
        Assert.True(pc.Audio.IsStreaming);

        await AudioRig.EventuallyAsync(() =>
        {
            pc.Time.Advance(TimeSpan.FromSeconds(5));
            return !pc.Audio.IsStreaming;
        });
    }
}
