using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using YnaLab.Bridge.Chats;
using YnaLab.Bridge.History;

namespace YnaLab.Bridge.Chat;

/// <summary>Only one Claude run at a time on this PC, whichever phone connection asks.</summary>
public sealed class ChatGate
{
    public SemaphoreSlim Semaphore { get; } = new(1, 1);
}

/// <summary>
/// WebSocket /ws/chat. Phone → bridge: user_message, stop, permission_response.
/// Bridge → phone: started, assistant_text, tool_use, done, error, busy, permission_request.
/// </summary>
internal sealed class ChatHub(
    IClaudeRunner runner,
    ChatGate gate,
    SessionRepository sessions,
    ChatCatalog chats,
    LiveSessions live,
    PermissionBroker broker,
    BridgeOptions options,
    TimeProvider time,
    ILogger<ChatHub> log)
{
    internal static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    public static void Map(WebApplication app) =>
        app.Map("/ws/chat", async (HttpContext ctx, ChatHub hub) =>
        {
            if (!ctx.WebSockets.IsWebSocketRequest)
            {
                ctx.Response.StatusCode = StatusCodes.Status400BadRequest;
                return;
            }
            using var socket = await ctx.WebSockets.AcceptWebSocketAsync();
            await hub.RunConnectionAsync(socket, ctx.RequestAborted);
        });

    public async Task RunConnectionAsync(WebSocket socket, CancellationToken aborted)
    {
        var connection = new Connection(socket);
        CancellationTokenSource? runCts = null;
        Task? runTask = null;

        try
        {
            while (socket.State == WebSocketState.Open)
            {
                var message = await ReceiveAsync(socket, aborted);
                if (message is null) break;

                var root = message.Value;
                switch (StreamJsonParser.Str(root, "type"))
                {
                    case "user_message":
                        if (runTask is { IsCompleted: false } || !gate.Semaphore.Wait(0))
                        {
                            await connection.SendAsync(new { type = "busy" });
                            break;
                        }
                        runCts = CancellationTokenSource.CreateLinkedTokenSource(aborted);
                        runTask = RunAsync(connection, root, runCts.Token);
                        break;

                    case "stop":
                        runCts?.Cancel();
                        break;

                    default:
                        OnOtherMessage(connection, root);
                        break;
                }
            }
        }
        catch (OperationCanceledException) { }
        catch (WebSocketException) { }
        finally
        {
            runCts?.Cancel();
            OnClosed(connection);
            if (socket.State == WebSocketState.CloseReceived)
            {
                try { await socket.CloseOutputAsync(WebSocketCloseStatus.NormalClosure, "bye", CancellationToken.None); }
                catch (WebSocketException) { }
            }
            if (runTask is not null)
            {
                try { await runTask; } catch { /* already reported */ }
            }
            runCts?.Dispose();
        }
    }

    private void OnOtherMessage(Connection connection, JsonElement root)
    {
        if (StreamJsonParser.Str(root, "type") == "permission_response"
            && StreamJsonParser.Str(root, "id") is { } id
            && root.TryGetProperty("allow", out var allow))
        {
            broker.Resolve(id, allow.ValueKind == JsonValueKind.True);
        }
    }

    private void OnClosed(Connection connection) => broker.DenyAll();

    private async Task RunAsync(Connection connection, JsonElement request, CancellationToken ct)
    {
        try
        {
            var text = StreamJsonParser.Str(request, "text") ?? "";
            var sessionId = StreamJsonParser.Str(request, "sessionId");
            if (sessionId is not null && !SessionRepository.IsValidId(sessionId)) sessionId = null;
            var agenda = request.TryGetProperty("agenda", out var a) && a.ValueKind == JsonValueKind.Array
                ? a.Deserialize<List<AgendaItem>>(Json)
                : null;

            var workingDir = options.WorkspaceDir;
            if (sessionId is not null && await sessions.CwdOfAsync(sessionId, ct) is { } cwd && Directory.Exists(cwd)) workingDir = cwd;

            var mode = CallModes.Parse(StreamJsonParser.Str(request, "mode"));
            var screen = request.TryGetProperty("screen", out var sc) && sc.ValueKind == JsonValueKind.Number ? sc.GetInt32() : 0;
            var prompt = PromptBuilder.Build(text, agenda);
            if (mode == CallMode.Briefing)
            {
                var now = time.GetLocalNow();
                var today = new DateTimeOffset(now.Date, now.Offset);
                var yesterday = await sessions.BetweenAsync(today.AddDays(-1), today, BriefingContext.LinesPerChat, ct);
                prompt = BriefingContext.Build(yesterday) + "\n\n" + prompt;
            }
            live.Refresh();
            var run = new ClaudeRun(prompt, sessionId, workingDir, mode, Math.Max(0, screen), InCopy: sessionId is not null && chats.IsOpen(sessionId));
            using var attached = broker.Attach(req => connection.SendAsync(
                new { type = "permission_request", id = req.Id, toolName = req.ToolName, summary = req.Summary }));
            await runner.RunAsync(run, ev => connection.SendAsync(ToMessage(ev)), ct);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            await connection.TrySendAsync(new { type = "done", sessionId = (string?)null, isError = false, stopped = true });
        }
        catch (Exception ex)
        {
            log.LogWarning(ex, "Chat run failed");
            await connection.TrySendAsync(new { type = "error", message = ex.Message });
        }
        finally
        {
            gate.Semaphore.Release();
        }
    }

    private static object ToMessage(ChatEvent ev) => ev switch
    {
        SessionStarted s => new { type = "started", sessionId = s.SessionId },
        AssistantText t => new { type = "assistant_text", text = t.Text },
        ToolUse u => new { type = "tool_use", name = u.Name, summary = u.Summary },
        Finished f => new { type = "done", sessionId = f.SessionId, isError = f.IsError },
        _ => throw new ArgumentOutOfRangeException(nameof(ev)),
    };

    private static async Task<JsonElement?> ReceiveAsync(WebSocket socket, CancellationToken ct)
    {
        var buffer = new byte[8 * 1024];
        using var ms = new MemoryStream();
        while (true)
        {
            var result = await socket.ReceiveAsync(buffer, ct);
            if (result.MessageType == WebSocketMessageType.Close) return null;
            ms.Write(buffer, 0, result.Count);
            if (ms.Length > 1024 * 1024) throw new WebSocketException("message too large");
            if (!result.EndOfMessage) continue;
            try
            {
                return JsonDocument.Parse(ms.ToArray()).RootElement.Clone();
            }
            catch (JsonException)
            {
                ms.SetLength(0); // ignore malformed message, keep listening
            }
        }
    }

    /// <summary>Serializes sends: the run and the receive loop may both write.</summary>
    public sealed class Connection(WebSocket socket)
    {
        private readonly SemaphoreSlim _send = new(1, 1);

        public async Task SendAsync(object message)
        {
            var bytes = JsonSerializer.SerializeToUtf8Bytes(message, Json);
            await _send.WaitAsync();
            try
            {
                await socket.SendAsync(bytes, WebSocketMessageType.Text, true, CancellationToken.None);
            }
            finally
            {
                _send.Release();
            }
        }

        public async Task SendBinaryAsync(byte[] bytes)
        {
            await _send.WaitAsync();
            try
            {
                await socket.SendAsync(bytes, WebSocketMessageType.Binary, true, CancellationToken.None);
            }
            finally
            {
                _send.Release();
            }
        }

        public async Task TrySendAsync(object message)
        {
            try
            {
                if (socket.State == WebSocketState.Open) await SendAsync(message);
            }
            catch (WebSocketException) { }
            catch (ObjectDisposedException) { }
        }
    }
}
