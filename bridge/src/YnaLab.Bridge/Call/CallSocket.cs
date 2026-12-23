using System.Net.WebSockets;
using System.Text.Json;

namespace YnaLab.Bridge.Call;

/// <summary>One connection of a phone to /ws/call: reads its messages and writes the ones of the call, from where it had arrived.</summary>
internal sealed class CallSocket(WebSocket socket, CallDesk desk, TimeProvider time)
{
    private const int LongestMessage = 256 * 1024;
    private const string NotUnderstood = "Questa versione dell'app non va d'accordo con il programma sul PC. Aggiornali tutti e due.";

    /// <summary>A phone that does not take a message for this long is gone; sounds are bigger.</summary>
    private static readonly TimeSpan TextLimit = TimeSpan.FromSeconds(5), SoundLimit = TimeSpan.FromSeconds(20);

    /// <summary>Ends everything about this connection.</summary>
    private readonly CancellationTokenSource _gone = new(Timeout.InfiniteTimeSpan, time);

    /// <summary>Ends the sending after the message in progress.</summary>
    private readonly CancellationTokenSource _enough = new();

    public static void Map(WebApplication app) =>
        app.Map("/ws/call", async (HttpContext http, CallDesk desk, TimeProvider time) =>
        {
            if (!http.WebSockets.IsWebSocketRequest)
            {
                http.Response.StatusCode = StatusCodes.Status400BadRequest;
                return;
            }
            using var socket = await http.WebSockets.AcceptWebSocketAsync();
            await new CallSocket(socket, desk, time).RunAsync(http.RequestAborted);
        });

    private async Task RunAsync(CancellationToken aborted)
    {
        await using var abort = aborted.Register(_gone.Cancel);
        try
        {
            if (await ReceiveAsync() is not { } first) return;
            if (CallHello.Read(first) is not { } hello)
            {
                await RefuseAsync(1, NotUnderstood);
                return;
            }
            if (await JoinAsync(hello) is not { } call)
            {
                await RefuseAsync(hello.LastSeq + 1, CallDesk.Closing);
                return;
            }
            var sending = SendAllAsync(call.Messages, hello.LastSeq);
            try
            {
                while (await ReceiveAsync() is { } message)
                {
                    call.Receive(message);
                    if (Json.Text(message, "type") == "bye") break;
                }
            }
            finally
            {
                call.Disconnect(this);
                await _enough.CancelAsync();
                await sending;
            }
            await CloseAsync();
        }
        catch (Exception ex) when (ex is OperationCanceledException or WebSocketException)
        {
            // The phone is gone; the call waits for it.
        }
    }

    private async Task RefuseAsync(int seq, string text)
    {
        await SendAsync(JsonSerializer.SerializeToUtf8Bytes(new { type = "ended", seq, text }), WebSocketMessageType.Text, TextLimit);
        await CloseAsync();
    }

    private async Task<PhoneCall?> JoinAsync(CallHello hello)
    {
        while (desk.Open(hello) is { } call)
        {
            if (await call.ConnectAsync(this, hello, _gone.Cancel)) return call;
            await call.Ended.WaitAsync(_gone.Token); // it was ending right now: a new one takes its place
        }
        return null;
    }

    private async Task SendAllAsync(MessageLog messages, int after)
    {
        try
        {
            while (true)
            {
                var message = await messages.NextAsync(after, _enough.Token);
                await SendAsync(message.Json, WebSocketMessageType.Text, TextLimit);
                if (message.Sound is not null) await SendAsync(message.Sound, WebSocketMessageType.Binary, SoundLimit);
                after = message.Seq;
                if (message.Type != "ended") continue;
                await CloseAsync();
                return;
            }
        }
        catch (OperationCanceledException) when (_enough.IsCancellationRequested) { }
        catch (Exception ex) when (ex is OperationCanceledException or WebSocketException or ObjectDisposedException)
        {
            await _gone.CancelAsync();
        }
    }

    private async Task SendAsync(byte[] bytes, WebSocketMessageType type, TimeSpan limit)
    {
        using var late = CancellationTokenSource.CreateLinkedTokenSource(_gone.Token);
        await using var timer = time.CreateTimer(_ => late.Cancel(), null, limit, Timeout.InfiniteTimeSpan);
        await socket.SendAsync(bytes, type, true, late.Token);
    }

    private async Task CloseAsync()
    {
        _gone.CancelAfter(TextLimit); // the phone has this long to say goodbye
        if (socket.State is WebSocketState.Open or WebSocketState.CloseReceived)
            await socket.CloseOutputAsync(WebSocketCloseStatus.NormalClosure, null, _gone.Token);
    }

    /// <summary>The next message that can be read; null when the phone closes.</summary>
    private async Task<JsonElement?> ReceiveAsync()
    {
        var buffer = new byte[8 * 1024];
        using var message = new MemoryStream();
        while (true)
        {
            var part = await socket.ReceiveAsync(buffer, _gone.Token);
            if (part.MessageType == WebSocketMessageType.Close) return null;
            message.Write(buffer, 0, part.Count);
            if (message.Length > LongestMessage) throw new WebSocketException("message too large");
            if (!part.EndOfMessage) continue;
            try
            {
                using var document = JsonDocument.Parse(message.ToArray());
                return document.RootElement.Clone();
            }
            catch (JsonException)
            {
                message.SetLength(0); // not for us: keep listening
            }
        }
    }
}
