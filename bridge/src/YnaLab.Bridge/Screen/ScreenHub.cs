using System.IO.Hashing;
using System.Net.WebSockets;
using System.Text.Json;
using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Screen;

/// <summary>
/// WebSocket /ws/screen: sends a header, then a JPEG only when the picture changes, one at a time and at most
/// fps per second; receives touch and keyboard messages from the phone.
/// </summary>
public sealed class ScreenHub(IScreens screens, IInputInjector input, ILogger<ScreenHub> log)
{
    private sealed class Settings
    {
        public int Fps = 10, Quality = 60, MaxWidth = 1280;
    }

    public static void Map(WebApplication app) =>
        app.Map("/ws/screen", async (HttpContext ctx, ScreenHub hub) =>
        {
            if (!ctx.WebSockets.IsWebSocketRequest)
            {
                ctx.Response.StatusCode = StatusCodes.Status400BadRequest;
                return;
            }
            var q = ctx.Request.Query;
            var settings = new Settings
            {
                Fps = Math.Clamp(int.TryParse(q["fps"], out var f) ? f : 10, 1, 30),
                Quality = Math.Clamp(int.TryParse(q["quality"], out var ql) ? ql : 60, 10, 95),
                MaxWidth = Math.Clamp(int.TryParse(q["maxWidth"], out var mw) ? mw : 1280, 320, 3840),
            };
            var index = int.TryParse(q["screen"], out var i) ? i : 0;
            using var socket = await ctx.WebSockets.AcceptWebSocketAsync();
            await hub.RunAsync(socket, index, settings, ctx.RequestAborted);
        });

    private async Task RunAsync(WebSocket socket, int index, Settings settings, CancellationToken aborted)
    {
        var connection = new ChatHub.Connection(socket);
        var screen = screens.List().FirstOrDefault(s => s.Index == index);
        if (screen is null)
        {
            await connection.TrySendAsync(new { type = "error", message = "schermo non trovato" });
            try { await socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "schermo non trovato", CancellationToken.None); } catch { }
            return;
        }

        await connection.SendAsync(new { type = "screen", index = screen.Index, width = screen.Width, height = screen.Height });

        using var cts = CancellationTokenSource.CreateLinkedTokenSource(aborted);
        var state = new InputState();
        var sender = SendFramesAsync(socket, connection, screen, settings, cts);
        try
        {
            await ReceiveAsync(socket, screen, settings, state, cts.Token);
        }
        finally
        {
            cts.Cancel();
            if (state.LeftDown)
            {
                // A drag interrupted by a dropped connection must not leave the PC's button pressed.
                try { input.Button(MouseButton.Left, false); } catch { }
            }
            try { await sender; } catch { }
            if (socket.State is WebSocketState.Open or WebSocketState.CloseReceived)
            {
                try { await socket.CloseOutputAsync(WebSocketCloseStatus.NormalClosure, "bye", CancellationToken.None); } catch { }
            }
        }
    }

    private sealed class InputState
    {
        public bool LeftDown;
    }

    private async Task SendFramesAsync(WebSocket socket, ChatHub.Connection connection, ScreenInfo screen, Settings settings, CancellationTokenSource connectionCts)
    {
        var ct = connectionCts.Token;
        ulong? lastHash = null;
        while (!ct.IsCancellationRequested && socket.State == WebSocketState.Open)
        {
            var started = DateTime.UtcNow;
            try
            {
                var frame = screens.Capture(screen.Index);
                var hash = XxHash64.HashToUInt64(frame.Bitmap);
                if (hash != lastHash)
                {
                    lastHash = hash;
                    var jpeg = JpegEncoder.Encode(frame, settings.Quality, settings.MaxWidth);
                    await connection.SendBinaryAsync(jpeg); // the next capture waits for this send: one frame in flight
                }
            }
            catch (ArgumentOutOfRangeException)
            {
                // Monitor unplugged: stop the whole connection so no input aims at a screen that is gone.
                await connection.TrySendAsync(new { type = "error", message = "schermo non trovato" });
                connectionCts.Cancel();
                return;
            }
            catch (WebSocketException) { return; }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                log.LogWarning(ex, "Screen capture failed"); // e.g. secure desktop (UAC) on screen; try again
            }

            var wait = TimeSpan.FromSeconds(1.0 / settings.Fps) - (DateTime.UtcNow - started);
            if (wait > TimeSpan.Zero) await Task.Delay(wait, ct);
        }
    }

    private async Task ReceiveAsync(WebSocket socket, ScreenInfo screen, Settings settings, InputState state, CancellationToken ct)
    {
        var buffer = new byte[16 * 1024];
        using var ms = new MemoryStream();
        while (socket.State == WebSocketState.Open)
        {
            WebSocketReceiveResult result;
            try { result = await socket.ReceiveAsync(buffer, ct); }
            catch (OperationCanceledException) { return; }
            catch (WebSocketException) { return; }
            if (result.MessageType == WebSocketMessageType.Close) return;
            ms.Write(buffer, 0, result.Count);
            if (ms.Length > 64 * 1024) { ms.SetLength(0); continue; }
            if (!result.EndOfMessage) continue;

            try
            {
                using var doc = JsonDocument.Parse(ms.ToArray());
                if (ct.IsCancellationRequested) return;
                Handle(doc.RootElement, screen, settings, state);
            }
            catch (Exception ex) when (ex is JsonException or ArgumentException or InvalidOperationException)
            {
                log.LogInformation("Ignored screen message: {Message}", ex.Message);
            }
            ms.SetLength(0);
        }
    }

    private void Handle(JsonElement m, ScreenInfo screen, Settings settings, InputState state)
    {
        double Num(string name, double fallback = double.NaN) =>
            m.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number ? v.GetDouble() : fallback;
        (int X, int Y) At() => ScreenMath.ToPixel(screen, Num("x"), Num("y"));

        switch (StreamJsonParser.Str(m, "type"))
        {
            case "tap": { var (x, y) = At(); input.Click(x, y, MouseButton.Left); break; }
            case "doubletap": { var (x, y) = At(); input.Click(x, y, MouseButton.Left, 2); break; }
            case "rightclick": { var (x, y) = At(); input.Click(x, y, MouseButton.Right); break; }
            case "down": { var (x, y) = At(); input.Move(x, y); input.Button(MouseButton.Left, true); state.LeftDown = true; break; }
            case "move": { var (x, y) = At(); input.Move(x, y); break; }
            case "up": { var (x, y) = At(); input.Move(x, y); input.Button(MouseButton.Left, false); state.LeftDown = false; break; }
            case "scroll": { var (x, y) = At(); input.Scroll(x, y, (int)Math.Clamp(Num("dy", 0), -50, 50)); break; }
            // Trackpad mode: relative moves and clicks where the cursor already is.
            case "cursor":
            {
                var (x, y) = ScreenMath.MoveBy(screen, input.CursorPosition(), (int)Math.Clamp(Num("dx", 0), -4000, 4000), (int)Math.Clamp(Num("dy", 0), -4000, 4000));
                input.Move(x, y);
                break;
            }
            case "click":
            {
                var (x, y) = ScreenMath.MoveBy(screen, input.CursorPosition(), 0, 0);
                var button = StreamJsonParser.Str(m, "button") == "right" ? MouseButton.Right : MouseButton.Left;
                input.Click(x, y, button, (int)Math.Clamp(Num("count", 1), 1, 3));
                break;
            }
            case "press": input.Button(MouseButton.Left, true); state.LeftDown = true; break;
            case "release": input.Button(MouseButton.Left, false); state.LeftDown = false; break;
            case "wheel":
            {
                var (x, y) = ScreenMath.MoveBy(screen, input.CursorPosition(), 0, 0);
                input.Scroll(x, y, (int)Math.Clamp(Num("dy", 0), -50, 50));
                break;
            }
            case "text" when StreamJsonParser.Str(m, "text") is { Length: > 0 and <= 2000 } text: input.Text(text); break;
            case "key" when StreamJsonParser.Str(m, "key") is { } key: input.Key(key); break;
            case "settings":
                settings.Fps = (int)Math.Clamp(Num("fps", settings.Fps), 1, 30);
                settings.Quality = (int)Math.Clamp(Num("quality", settings.Quality), 10, 95);
                settings.MaxWidth = (int)Math.Clamp(Num("maxWidth", settings.MaxWidth), 320, 3840);
                break;
        }
    }
}
