using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using YnaLab.Bridge.Chats;
using YnaLab.Bridge.History;

namespace YnaLab.Bridge.Chat;

/// <summary>Only one Claude run at a time on this PC, whichever phone connection asks.</summary>
public sealed class ChatGate
{
    private volatile bool _ending;
    private int _waiting;

    public SemaphoreSlim Semaphore { get; } = new(1, 1);

    /// <summary>The run has given its answer or was stopped, but Claude Code takes up to some seconds to close.</summary>
    public void Ending() => _ending = true;

    public void Leave()
    {
        _ending = false;
        Semaphore.Release();
    }

    /// <summary>Enters at once, or when the run that is ending has closed: one can wait. Null when Claude is really busy.</summary>
    public Task? Enter(CancellationToken ct)
    {
        var ending = _ending; // read first: the run can close right now
        if (Semaphore.Wait(0, CancellationToken.None)) return Task.CompletedTask;
        return ending && Interlocked.Exchange(ref _waiting, 1) == 0 ? WaitAsync(ct) : null;
    }

    private async Task WaitAsync(CancellationToken ct)
    {
        try { await Semaphore.WaitAsync(ct); }
        finally { Volatile.Write(ref _waiting, 0); }
    }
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
        var connection = new Connection(socket, limit: TimeSpan.FromSeconds(5));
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
                        var next = CancellationTokenSource.CreateLinkedTokenSource(aborted);
                        if (gate.Enter(next.Token) is not { } entered)
                        {
                            next.Dispose();
                            await connection.SendAsync(new { type = "busy" });
                            break;
                        }
                        runCts = next;
                        runTask = RunAsync(connection, root, entered, next.Token);
                        break;

                    case "stop":
                        if (runTask is { IsCompleted: false }) gate.Ending();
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
            if (runTask is { IsCompleted: false })
            {
                gate.Ending();
                runCts?.Cancel();
                broker.DenyAll();
            }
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

    private async Task RunAsync(Connection connection, JsonElement request, Task entered, CancellationToken ct)
    {
        try
        {
            await entered;
        }
        catch (OperationCanceledException)
        {
            await connection.TrySendAsync(new { type = "done", sessionId = (string?)null, isError = false, stopped = true });
            return;
        }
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
            await runner.RunAsync(run, ev =>
            {
                if (ev is Finished) gate.Ending();
                return connection.SendAsync(ToMessage(ev));
            }, ct);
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
            gate.Leave();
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
    /// <param name="socket">The phone.</param>
    /// <param name="limit">How long the phone can take for a message before it counts as gone.</param>
    public sealed class Connection(WebSocket socket, TimeSpan? limit = null)
    {
        private readonly SemaphoreSlim _send = new(1, 1);

        public async Task SendAsync(object message)
        {
            var bytes = JsonSerializer.SerializeToUtf8Bytes(message, Json);
            await _send.WaitAsync();
            try
            {
                using var late = new CancellationTokenSource(limit ?? Timeout.InfiniteTimeSpan);
                await socket.SendAsync(bytes, WebSocketMessageType.Text, true, late.Token);
            }
            catch (OperationCanceledException)
            {
                socket.Abort(); // the phone takes nothing more: its run must not keep the others out
                throw new WebSocketException("The phone does not read.");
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
