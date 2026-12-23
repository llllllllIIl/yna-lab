using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Text;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Tests;

public class PhoneSocketsTests
{
    /// <summary>A real server and two phones that go to sleep: they keep the connection but never answer. It takes 25 seconds.</summary>
    [Fact]
    public async Task A_phone_that_does_not_answer_loses_the_screen_but_not_claude()
    {
        var builder = WebApplication.CreateSlimBuilder();
        builder.Logging.ClearProviders();
        builder.WebHost.UseUrls("http://127.0.0.1:0");
        await using var app = builder.Build();
        app.UsePhoneSockets();
        var claudeEnded = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var screenEnded = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        app.Map("/claude", async (HttpContext http) => await ReadAsync(await http.WebSockets.AcceptWebSocketAsync(), claudeEnded));
        app.Map("/screen", async (HttpContext http) => await ReadAsync(await http.WebSockets.AcceptWatchedAsync(), screenEnded));
        await app.StartAsync();
        var port = new Uri(app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single()).Port;

        using var claude = await ConnectAsync(port, "/claude");
        using var screen = await ConnectAsync(port, "/screen");
        await screenEnded.Task.WaitAsync(TimeSpan.FromMinutes(2));
        await Task.Delay(TimeSpan.FromSeconds(1));
        Assert.False(claudeEnded.Task.IsCompleted);
    }

    private static async Task ReadAsync(WebSocket socket, TaskCompletionSource ended)
    {
        try { await socket.ReceiveAsync(new byte[16], CancellationToken.None); }
        finally { ended.TrySetResult(); }
    }

    private static async Task<TcpClient> ConnectAsync(int port, string path)
    {
        var client = new TcpClient();
        await client.ConnectAsync(IPAddress.Loopback, port);
        await client.GetStream().WriteAsync(Encoding.ASCII.GetBytes(
            $"GET {path} HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: AAAAAAAAAAAAAAAAAAAAAA==\r\n\r\n"));
        return client;
    }

    /// <summary>A phone that reads nothing more: without a limit its run would keep every other call out.</summary>
    [Fact]
    public async Task A_message_that_the_phone_does_not_take_ends_the_connection()
    {
        using var socket = new StuckSocket();
        var sending = new ChatHub.Connection(socket, TimeSpan.FromMilliseconds(100)).SendAsync(new { type = "assistant_text" });
        await Assert.ThrowsAsync<WebSocketException>(() => sending.WaitAsync(TimeSpan.FromSeconds(20)));
        Assert.Equal(WebSocketState.Aborted, socket.State);
    }

    private sealed class StuckSocket : WebSocket
    {
        private WebSocketState _state = WebSocketState.Open;

        public override WebSocketCloseStatus? CloseStatus => null;
        public override string? CloseStatusDescription => null;
        public override string? SubProtocol => null;
        public override WebSocketState State => _state;
        public override void Abort() => _state = WebSocketState.Aborted;
        public override void Dispose() { }
        public override Task CloseAsync(WebSocketCloseStatus status, string? description, CancellationToken ct) => Task.CompletedTask;
        public override Task CloseOutputAsync(WebSocketCloseStatus status, string? description, CancellationToken ct) => Task.CompletedTask;
        public override Task<WebSocketReceiveResult> ReceiveAsync(ArraySegment<byte> buffer, CancellationToken ct) => throw new NotSupportedException();
        public override Task SendAsync(ArraySegment<byte> buffer, WebSocketMessageType type, bool end, CancellationToken ct) => Task.Delay(Timeout.Infinite, ct);
    }
}
