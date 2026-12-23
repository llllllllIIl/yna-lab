using System.Net.WebSockets;

namespace YnaLab.Bridge;

/// <summary>
/// The WebSockets of the phones. A locked phone does not answer, and that alone must not end what Claude is doing:
/// only the connections that hold something of the PC want an answer.
/// </summary>
public static class PhoneSockets
{
    private static readonly TimeSpan Pause = TimeSpan.FromSeconds(10), Silence = TimeSpan.FromSeconds(15);

    public static void UsePhoneSockets(this WebApplication app) =>
        app.UseWebSockets(new WebSocketOptions { KeepAliveInterval = Pause });

    /// <summary>For the screen, its mouse and keyboard, the sound: a phone that disappears is noticed within 25 seconds.</summary>
    public static Task<WebSocket> AcceptWatchedAsync(this WebSocketManager sockets) =>
        sockets.AcceptWebSocketAsync(new WebSocketAcceptContext { KeepAliveInterval = Pause, KeepAliveTimeout = Silence });
}
