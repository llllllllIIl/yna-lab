using System.Net.WebSockets;
using System.Text.Json;
using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Common;

namespace YnaLab.Bridge.Events;

/// <summary>WebSocket /ws/events: hello, then what was missed, then everything as it happens.</summary>
internal sealed class EventSocket(EventBus bus, Notifications notifications, IChatCatalog chats, PcReader pc, ILogger<EventSocket> log)
{
    private const int LongestMessage = 16 * 1024;

    /// <summary>A phone that disappeared without a word stops taking data: after this its connection is dropped.</summary>
    private static readonly TimeSpan SendPatience = TimeSpan.FromSeconds(10);

    public static void Map(WebApplication app) =>
        app.Map("/ws/events", async (HttpContext http, EventSocket events) =>
        {
            if (!http.WebSockets.IsWebSocketRequest)
            {
                http.Response.StatusCode = StatusCodes.Status400BadRequest;
                return;
            }
            long? since = long.TryParse(http.Request.Query["since"], out var last) && last > 0 ? last : null;
            using var socket = await http.WebSockets.AcceptWebSocketAsync();
            await events.RunAsync(socket, since, http.RequestAborted);
        });

    internal async Task RunAsync(WebSocket socket, long? since, CancellationToken aborted)
    {
        using var closing = CancellationTokenSource.CreateLinkedTokenSource(aborted);
        var listener = new EventListener();
        var sending = SendAsync(socket, listener, since, closing);
        try
        {
            await ReceiveAsync(socket, listener, closing.Token);
        }
        catch (Exception e) when (e is WebSocketException or OperationCanceledException) { }
        finally
        {
            await closing.CancelAsync();
            await sending;
            bus.Leave(listener); // last, because a phone that was behind joins again while sending
        }
        if (socket.State == WebSocketState.CloseReceived)
        {
            try { await socket.CloseOutputAsync(WebSocketCloseStatus.NormalClosure, null, CancellationToken.None); }
            catch (WebSocketException) { }
        }
    }

    private async Task SendAsync(WebSocket socket, EventListener listener, long? since, CancellationTokenSource closing)
    {
        var ct = closing.Token;
        try
        {
            await GreetAsync(since);
            while (true)
            {
                await SendOneAsync(await listener.NextAsync(ct));
                if (listener.IsBehind) await GreetAsync(since: 0);
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (Exception e)
        {
            // Whatever went wrong, the phone connects again and starts from the last event it received.
            log.LogInformation("A phone stopped following the events: {Reason}", e.Message);
            socket.Abort();
            await closing.CancelAsync();
        }

        async Task GreetAsync(long? since)
        {
            var joining = bus.Join(listener, since);
            // Before hello, whose number is then the one to start again from.
            if (joining.IsLost) await SendOneAsync(Bytes(new { type = "reset" }));
            var player = await pc.PlayerAsync();
            await SendOneAsync(Bytes(new
            {
                type = "hello",
                seq = joining.Seq,
                unread = notifications.Unread,
                chats = chats.List().Where(c => c.State != ChatState.Closed),
                status = pc.Status(),
                media = player.Media,
                volume = player.Volume,
            }));
            foreach (var missed in joining.Missed) await SendOneAsync(missed);
        }

        async Task SendOneAsync(byte[] message)
        {
            using var late = CancellationTokenSource.CreateLinkedTokenSource(ct);
            late.CancelAfter(SendPatience);
            await socket.SendAsync(message, WebSocketMessageType.Text, true, late.Token);
        }
    }

    private static byte[] Bytes<T>(T message) => JsonSerializer.SerializeToUtf8Bytes(message, BridgeJson.Options);

    private async Task ReceiveAsync(WebSocket socket, EventListener listener, CancellationToken ct)
    {
        var buffer = new byte[LongestMessage];
        var length = 0;
        while (true)
        {
            var part = await socket.ReceiveAsync(buffer.AsMemory(length), ct);
            if (part.MessageType == WebSocketMessageType.Close) return;
            length += part.Count;
            if (!part.EndOfMessage)
            {
                if (length == buffer.Length) length = 0; // nothing in the contract is this long
                continue;
            }
            Handle(buffer.AsMemory(0, length), listener);
            length = 0;
        }
    }

    private void Handle(ReadOnlyMemory<byte> message, EventListener listener)
    {
        try
        {
            using var json = JsonDocument.Parse(message);
            var root = json.RootElement;
            if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("type", out var type) || !type.ValueEquals("watch")) return;
            if (!root.TryGetProperty("topics", out var topics) || topics.ValueKind != JsonValueKind.Array) return;
            bus.Watch(listener, [.. topics.EnumerateArray().Where(t => t.ValueKind == JsonValueKind.String).Select(t => t.GetString()!)]);
        }
        catch (JsonException) { } // not for us
    }
}
