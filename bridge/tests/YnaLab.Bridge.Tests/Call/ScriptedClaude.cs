using System.Text.Json;
using System.Threading.Channels;
using YnaLab.Bridge.Call;
using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Tests.Call;

/// <summary>A claude whose lines are written by the test, one by one.</summary>
internal sealed class ScriptedClaude : IClaudeLauncher
{
    private readonly Channel<ScriptedProcess> _started = Channel.CreateUnbounded<ScriptedProcess>();

    /// <summary>Answers "initialize" by itself.</summary>
    public bool AutoReady { get; set; } = true;
    public bool Missing { get; set; }
    public int Count { get; private set; }
    public int Refused { get; private set; }

    public IClaudeProcess Start(ClaudeStart start)
    {
        if (Missing)
        {
            Refused++;
            throw new ClaudeMissingException();
        }
        var process = new ScriptedProcess(start, AutoReady);
        Count++;
        _started.Writer.TryWrite(process);
        return process;
    }

    public async Task<ScriptedProcess> NextAsync()
    {
        using var limit = new CancellationTokenSource(TimeSpan.FromMilliseconds(CallPhone.Patience));
        return await _started.Reader.ReadAsync(limit.Token);
    }

    public bool NoneStarted => !_started.Reader.TryPeek(out _);
}

internal sealed class ScriptedProcess(ClaudeStart start, bool autoReady) : IClaudeProcess
{
    private readonly Channel<string> _lines = Channel.CreateUnbounded<string>();
    private readonly Channel<JsonElement> _written = Channel.CreateUnbounded<JsonElement>();
    private CountingReader? _reader;
    private int _said;
    private readonly TaskCompletionSource _gone = new(TaskCreationOptions.RunContinuationsAsynchronously);

    public ClaudeStart Start => start;
    public ChannelReader<string> Lines => _reader ??= new CountingReader(_lines.Reader);
    public IReadOnlyList<string> LastErrors { get; set; } = [];
    public bool Killed { get; private set; }
    public bool Closed { get; private set; }
    public Task Gone => _gone.Task.WaitAsync(TimeSpan.FromMilliseconds(CallPhone.Patience));

    public void Write(string line)
    {
        Assert.DoesNotContain('\n', line);
        var message = JsonDocument.Parse(line).RootElement.Clone();
        if (autoReady && message.TryGetProperty("request", out var r) && r.GetProperty("subtype").GetString() == "initialize") Ready();
        else _written.Writer.TryWrite(message);
    }

    public Task CloseAsync()
    {
        Closed = true;
        Exit();
        return Task.CompletedTask;
    }

    public void Kill()
    {
        Killed = true;
        Exit();
    }

    public void Exit()
    {
        _lines.Writer.TryComplete();
        _gone.TrySetResult();
    }

    public void Raw(string line)
    {
        Interlocked.Increment(ref _said);
        _lines.Writer.TryWrite(line);
    }

    /// <summary>Ends when the bridge has dealt with every line written so far, "ready" included: only then a test can move the clock.</summary>
    public Task HandledAsync() => CallApp.WaitUntilAsync(() => Volatile.Read(ref _said) is > 0 and var said && _reader?.Handled == said);
    public void Line(object message) => Raw(JsonSerializer.Serialize(message));

    public void Ready() => Line(new { type = "control_response", response = new { subtype = "success", request_id = "init", response = new { } } });

    public async Task<JsonElement> ReadAsync()
    {
        using var limit = new CancellationTokenSource(TimeSpan.FromMilliseconds(CallPhone.Patience));
        return await _written.Reader.ReadAsync(limit.Token);
    }

    public bool NothingWritten => !_written.Reader.TryPeek(out _);

    /// <summary>The next thing said to Claude: its text and its id.</summary>
    public async Task<(string Text, string Id)> HearAsync()
    {
        var m = await ReadAsync();
        Assert.Equal("user", m.GetProperty("type").GetString());
        Assert.True(m.GetProperty("client_composed").GetBoolean());
        return (m.GetProperty("message").GetProperty("content").GetString()!, m.GetProperty("uuid").GetString()!);
    }

    public async Task<string> InterruptedAsync()
    {
        var m = await ReadAsync();
        Assert.Equal("control_request", m.GetProperty("type").GetString());
        Assert.Equal("interrupt", m.GetProperty("request").GetProperty("subtype").GetString());
        return m.GetProperty("request_id").GetString()!;
    }

    public async Task<JsonElement> AnsweredAsync(string requestId)
    {
        var m = (await ReadAsync()).GetProperty("response");
        Assert.Equal(requestId, m.GetProperty("request_id").GetString());
        return m.GetProperty("response");
    }

    public void Init() => Line(new { type = "system", subtype = "init", session_id = start.SessionId, claude_code_version = "2.1.353", model = "test" });

    public void Say(string text)
    {
        Line(new { type = "stream_event", @event = new { type = "content_block_start", index = 0, content_block = new { type = "text", text = "" } } });
        for (var i = 0; i < text.Length; i += 7) Delta(text[i..Math.Min(text.Length, i + 7)]);
        Line(new { type = "stream_event", @event = new { type = "content_block_stop", index = 0 } });
        Line(new { type = "assistant", message = new { role = "assistant", content = new[] { new { type = "text", text } } } });
    }

    public void Delta(string text) =>
        Line(new { type = "stream_event", @event = new { type = "content_block_delta", index = 0, delta = new { type = "text_delta", text } } });

    public void Tool(string name, string id, object? input = null)
    {
        Line(new { type = "stream_event", @event = new { type = "content_block_start", index = 1, content_block = new { type = "tool_use", id, name, input = new { } } } });
        Line(new { type = "assistant", message = new { role = "assistant", content = new[] { new { type = "tool_use", id, name, input = input ?? new { } } } } });
    }

    public void ToolDone(string id) =>
        Line(new { type = "user", message = new { role = "user", content = new[] { new { type = "tool_result", tool_use_id = id, content = "ok" } } } });

    public void Ask(string requestId, string tool, object input) =>
        Line(new { type = "control_request", request_id = requestId, request = new { subtype = "can_use_tool", tool_name = tool, input, tool_use_id = "t-" + requestId } });

    public void Withdraw(string requestId) => Line(new { type = "control_cancel_request", request_id = requestId });

    public void Ack(string interruptId, params string[] cancelled) =>
        Line(new { type = "control_response", response = new { subtype = "success", request_id = interruptId, response = new { still_queued = Array.Empty<string>(), cancelled } } });

    public void Done(string? result = null) => Line(new { type = "result", subtype = "success", is_error = false, result = result ?? "", session_id = start.SessionId });

    public void Aborted() => Line(new { type = "result", subtype = "error_during_execution", is_error = true, session_id = start.SessionId });

    /// <summary>Words written by Claude Code itself, not by the model.</summary>
    public void Synthetic(string text, bool isError = false)
    {
        Line(new { type = "assistant", message = new { role = "assistant", model = "<synthetic>", content = new[] { new { type = "text", text } } } });
        Line(new { type = "result", subtype = "success", is_error = isError, result = text });
    }

    public void Failed(string? error, string? apiError = null, int? status = null)
    {
        Line(new { type = "assistant", error, api_error = apiError, message = new { role = "assistant", content = new[] { new { type = "text", text = "API Error: raw text for programmers" } } } });
        Line(new { type = "result", subtype = "success", is_error = true, api_error = apiError, api_error_status = status, result = "API Error: raw text for programmers" });
    }
}

internal sealed class CountingReader(ChannelReader<string> lines) : ChannelReader<string>
{
    private int _read, _handled;

    /// <summary>Lines given to the bridge after which it asked for more.</summary>
    public int Handled => Volatile.Read(ref _handled);

    public override bool TryRead([System.Diagnostics.CodeAnalysis.MaybeNullWhen(false)] out string item)
    {
        Volatile.Write(ref _handled, _read);
        if (!lines.TryRead(out item)) return false;
        _read++;
        return true;
    }

    public override ValueTask<bool> WaitToReadAsync(CancellationToken ct = default) => lines.WaitToReadAsync(ct);
}
