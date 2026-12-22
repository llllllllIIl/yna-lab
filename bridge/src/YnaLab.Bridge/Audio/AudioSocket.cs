using System.Net.WebSockets;
using System.Text.Json;
using YnaLab.Bridge.Common;

namespace YnaLab.Bridge.Audio;

/// <summary>WebSocket /ws/audio: the format, then one binary message per packet.</summary>
internal static class AudioSocket
{
    public static async Task HandleAsync(HttpContext ctx, AudioBroadcaster audio, TimeProvider time, IHostApplicationLifetime bridge)
    {
        if (!ctx.WebSockets.IsWebSocketRequest || CodecOf(ctx.Request.Query["codec"]) is not { } codec)
        {
            ctx.Response.StatusCode = StatusCodes.Status400BadRequest;
            return;
        }

        using var socket = await ctx.WebSockets.AcceptWebSocketAsync();
        using var connection = CancellationTokenSource.CreateLinkedTokenSource(ctx.RequestAborted, bridge.ApplicationStopping);
        var closed = WaitForCloseAsync(socket, connection);
        try
        {
            using var listener = await audio.ListenAsync(codec, connection.Token);
            await SendAsync(socket, listener, time, connection.Token);
        }
        catch (AudioUnavailableException ex)
        {
            await TrySendJsonAsync(socket, new { type = "error", message = ex.Message }, connection.Token);
        }
        catch (Exception ex) when (ex is OperationCanceledException or WebSocketException) { } // the phone has gone

        await TryCloseAsync(socket);
        connection.CancelAfter(TimeSpan.FromSeconds(5)); // for the phone to answer the close
        await closed;
    }

    private static AudioCodec? CodecOf(string? name) => name switch
    {
        null or "" or "pcm16" => AudioCodec.Pcm16,
        "aac" => AudioCodec.Aac,
        _ => null,
    };

    private static async Task SendAsync(WebSocket socket, AudioListener listener, TimeProvider time, CancellationToken ct)
    {
        var format = listener.Format;
        await SendJsonAsync(socket, Message(format), ct);

        var buffer = new byte[AudioPacketHeader.Size];
        long? began = null;
        await foreach (var (packet, number, lost) in listener.ReadAsync(ct))
        {
            if (packet.Format != format)
            {
                format = packet.Format;
                await SendJsonAsync(socket, Message(format), ct);
            }

            var size = AudioPacketHeader.Size + packet.Payload.Length;
            if (buffer.Length < size) buffer = new byte[size];
            began ??= packet.CapturedAt;
            var elapsed = Math.Max(0, time.GetElapsedTime(began.Value, packet.CapturedAt).TotalMilliseconds);
            AudioPacketHeader.Write(buffer, lost, packet.Silence, packet.Frames, number, (long)Math.Round(elapsed));
            packet.Payload.Span.CopyTo(buffer.AsSpan(AudioPacketHeader.Size));
            await socket.SendAsync(buffer.AsMemory(0, size), WebSocketMessageType.Binary, true, ct);
        }
    }

    private static object Message(AudioFormat format) => new
    {
        type = "format",
        codec = format.Codec == AudioCodec.Aac ? "aac" : "pcm16",
        sampleRate = format.SampleRate,
        channels = 2,
        framesPerPacket = format.FramesPerPacket,
    };

    /// <summary>The phone has nothing to say here; reading is how its close, or its disappearance, is noticed.</summary>
    private static async Task WaitForCloseAsync(WebSocket socket, CancellationTokenSource connection)
    {
        var buffer = new byte[1024];
        try
        {
            while ((await socket.ReceiveAsync(buffer, connection.Token)).MessageType != WebSocketMessageType.Close) { }
        }
        catch (Exception ex) when (ex is OperationCanceledException or WebSocketException) { }
        await connection.CancelAsync();
    }

    private static ValueTask SendJsonAsync(WebSocket socket, object message, CancellationToken ct) =>
        socket.SendAsync(JsonSerializer.SerializeToUtf8Bytes(message, BridgeJson.Options).AsMemory(), WebSocketMessageType.Text, true, ct);

    private static async Task TrySendJsonAsync(WebSocket socket, object message, CancellationToken ct)
    {
        try { await SendJsonAsync(socket, message, ct); }
        catch (Exception ex) when (ex is OperationCanceledException or WebSocketException) { }
    }

    private static async Task TryCloseAsync(WebSocket socket)
    {
        if (socket.State is not (WebSocketState.Open or WebSocketState.CloseReceived)) return;
        try { await socket.CloseOutputAsync(WebSocketCloseStatus.NormalClosure, null, CancellationToken.None); }
        catch (WebSocketException) { }
    }
}
