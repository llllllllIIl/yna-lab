using System.Net.WebSockets;
using System.Text;
using System.Text.Json;

namespace YnaLab.Bridge.Tests;

/// <summary>Small JSON-over-WebSocket client for tests.</summary>
public sealed class WsClient(WebSocket socket) : IAsyncDisposable
{
    public WebSocket Socket => socket;

    public static async Task<WsClient> ConnectAsync(TestApp app, string path, string? query = null)
    {
        var token = await app.PairAsync();
        var ws = app.Server.CreateWebSocketClient();
        var extra = query is null ? "" : "&" + query;
        var socket = await ws.ConnectAsync(new Uri($"ws://localhost{path}?token={token}{extra}"), CancellationToken.None);
        return new WsClient(socket);
    }

    public Task SendAsync(object message) =>
        socket.SendAsync(JsonSerializer.SerializeToUtf8Bytes(message, new JsonSerializerOptions(JsonSerializerDefaults.Web)),
            WebSocketMessageType.Text, true, CancellationToken.None);

    public async Task<JsonElement> ReceiveAsync(int timeoutMs = 5000)
    {
        using var cts = new CancellationTokenSource(timeoutMs);
        var buffer = new byte[16 * 1024];
        using var ms = new MemoryStream();
        WebSocketReceiveResult result;
        do
        {
            result = await socket.ReceiveAsync(buffer, cts.Token);
            if (result.MessageType == WebSocketMessageType.Close) throw new InvalidOperationException("socket closed");
            ms.Write(buffer, 0, result.Count);
        } while (!result.EndOfMessage);
        return JsonDocument.Parse(Encoding.UTF8.GetString(ms.ToArray())).RootElement.Clone();
    }

    /// <summary>Receives one message of any kind (text or binary).</summary>
    public async Task<(WebSocketMessageType Type, byte[] Data)> ReceiveRawAsync(int timeoutMs = 5000)
    {
        using var cts = new CancellationTokenSource(timeoutMs);
        var buffer = new byte[64 * 1024];
        using var ms = new MemoryStream();
        WebSocketReceiveResult result;
        do
        {
            result = await socket.ReceiveAsync(buffer, cts.Token);
            if (result.MessageType == WebSocketMessageType.Close) throw new InvalidOperationException("socket closed");
            ms.Write(buffer, 0, result.Count);
        } while (!result.EndOfMessage);
        return (result.MessageType, ms.ToArray());
    }

    /// <summary>Receives until a message of the given type arrives.</summary>
    public async Task<JsonElement> ReceiveTypeAsync(string type, int timeoutMs = 5000)
    {
        while (true)
        {
            var m = await ReceiveAsync(timeoutMs);
            if (m.GetProperty("type").GetString() == type) return m;
        }
    }

    public async ValueTask DisposeAsync()
    {
        if (socket.State == WebSocketState.Open)
        {
            try { await socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "bye", CancellationToken.None); } catch { }
        }
        socket.Dispose();
    }
}
