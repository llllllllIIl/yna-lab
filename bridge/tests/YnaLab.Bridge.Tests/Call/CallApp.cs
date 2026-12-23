using System.Net.Http.Json;
using System.Net.WebSockets;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Call;
using YnaLab.Bridge.Chat;
using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Events;
using YnaLab.Bridge.Voice;

namespace YnaLab.Bridge.Tests.Call;

/// <summary>The bridge with a Claude, chats, voices and a clock written by hand.</summary>
internal sealed class CallApp : IAsyncDisposable
{
    public ScriptedClaude Claude { get; } = new();
    public FakeTimeProvider Time { get; } = new(FakeChats.Now);
    public FakeChats Chats { get; } = new();
    public FakeSpeaker Speaker { get; } = new();
    public FakeBus Bus { get; } = new();
    public TestApp App { get; }

    public CallApp(Action<IServiceCollection>? more = null)
    {
        App = new TestApp(s =>
        {
            s.AddSingleton<TimeProvider>(Time);
            s.AddSingleton<IClaudeLauncher>(Claude);
            s.AddSingleton<IChatCatalog>(Chats);
            s.AddSingleton<IChatReplies>(Chats);
            s.AddSingleton<ISpeaker>(Speaker);
            s.AddSingleton<IEventBus>(Bus);
            more?.Invoke(s);
        });
        _ = App.Services; // starts it: some tests begin before the phone connects
    }

    public async Task<CallPhone> DialAsync(object? hello = null, string? callId = null, int lastSeq = 0, string mode = "pc", string? voice = null, object? context = null)
    {
        var phone = new CallPhone(await WsClient.ConnectAsync(App, "/ws/call"), callId ?? Guid.NewGuid().ToString());
        await phone.SendAsync(hello ?? new { type = "hello", v = 2, callId = phone.CallId, mode, lastSeq, model = (string?)null, voice, context = context ?? new { now = "2026-12-22T10:41:00+01:00" } });
        return phone;
    }

    /// <summary>A phone already in a call, and the Claude that answers it.</summary>
    public async Task<(CallPhone Phone, ScriptedProcess Claude)> CallAsync(string? voice = null, string mode = "pc", object? context = null)
    {
        var phone = await DialAsync(voice: voice, mode: mode, context: context);
        await phone.NextAsync("ready");
        var claude = await Claude.NextAsync();
        if (Claude.AutoReady) await claude.HandledAsync();
        return (phone, claude);
    }

    /// <summary>Ends when the bridge has written a message of this type for the phone, that may be away.</summary>
    public async Task WroteAsync(ScriptedProcess claude, string type)
    {
        using var limit = new CancellationTokenSource(TimeSpan.FromMilliseconds(CallPhone.Patience));
        var log = App.Services.GetRequiredService<CallDesk>().ByKey(claude.Start.Key)!.Messages;
        for (var message = await log.NextAsync(0, limit.Token); message.Type != type;) message = await log.NextAsync(message.Seq, limit.Token);
    }

    /// <summary>What the bridge answers to a request of Claude's MCP client. Key: the one of the call, if any.</summary>
    public async Task<JsonElement> McpAsync(string? key, string method, object? parameters = null)
    {
        using var client = App.CreateClient();
        client.DefaultRequestHeaders.Add(McpSecret.Header, App.Services.GetRequiredService<McpSecret>().Value);
        client.DefaultRequestHeaders.Add("Accept", "application/json, text/event-stream");
        if (key is not null) client.DefaultRequestHeaders.Add(CurrentCall.Header, key);
        var response = await client.PostAsJsonAsync("/mcp", new { jsonrpc = "2.0", id = 1, method, @params = parameters ?? new { } });
        response.EnsureSuccessStatusCode();
        var data = (await response.Content.ReadAsStringAsync()).Split('\n').Last(l => l.StartsWith("data: ", StringComparison.Ordinal))["data: ".Length..];
        return JsonDocument.Parse(data).RootElement.GetProperty("result").Clone();
    }

    public async Task<ToolReply> UseAsync(ScriptedProcess claude, string tool, object? arguments = null) =>
        new(await McpAsync(claude.Start.Key, "tools/call", new { name = tool, arguments = arguments ?? new { } }));

    /// <summary>For what the bridge does by itself, without a message to wait for.</summary>
    public static async Task WaitUntilAsync(Func<bool> condition)
    {
        using var limit = new CancellationTokenSource(TimeSpan.FromMilliseconds(CallPhone.Patience));
        while (!condition()) await Task.Delay(5, limit.Token);
    }

    public async ValueTask DisposeAsync() => await App.DisposeAsync();
}

/// <summary>What Claude gets from a tool.</summary>
internal sealed record ToolReply(JsonElement Result)
{
    public bool Failed => Result.TryGetProperty("isError", out var e) && e.GetBoolean();
    public string Text => string.Join('\n', Result.GetProperty("content").EnumerateArray().Where(c => c.GetProperty("type").GetString() == "text").Select(c => c.GetProperty("text").GetString()));
    public int Images => Result.GetProperty("content").EnumerateArray().Count(c => c.GetProperty("type").GetString() == "image");
}

internal sealed class CallPhone(WsClient socket, string callId) : IAsyncDisposable
{
    /// <summary>In milliseconds. Long, because the PC that runs the tests can be busy: only a failure waits this much.</summary>
    public const int Patience = 40_000;

    public string CallId => callId;
    public int LastSeq { get; private set; }
    public WsClient Socket => socket;

    public Task SendAsync(object message) => socket.SendAsync(message);

    public async Task<string> SayAsync(string text, object? context = null)
    {
        var id = Guid.NewGuid().ToString();
        await SendAsync(new { type = "say", id, text, context });
        return id;
    }

    /// <summary>The next message, that must be of this type.</summary>
    public async Task<JsonElement> NextAsync(string type)
    {
        while (true)
        {
            var message = await socket.ReceiveAsync(Patience);
            var arrived = message.GetProperty("type").GetString();
            var seq = message.GetProperty("seq").GetInt32();
            Assert.True(seq > LastSeq, $"{arrived} has number {seq} after {LastSeq}");
            LastSeq = seq;
            if (arrived == "started" && type != arrived) continue; // it comes when Claude is ready, whatever else happens
            Assert.Equal(type, arrived);
            return message;
        }
    }

    public async Task<string> SentenceAsync() => (await NextAsync("sentence")).GetProperty("text").GetString()!;

    public async Task<byte[]> SamplesAsync()
    {
        var (type, data) = await socket.ReceiveRawAsync(Patience);
        Assert.Equal(WebSocketMessageType.Binary, type);
        return data;
    }

    /// <summary>The bridge closes the connection, maybe after some last messages.</summary>
    public async Task ClosedAsync()
    {
        var error = await Assert.ThrowsAnyAsync<Exception>(async () =>
        {
            while (true) await socket.ReceiveAsync(Patience);
        });
        Assert.False(error is OperationCanceledException, "it did not close");
    }

    /// <summary>The network goes away, without a goodbye.</summary>
    public void Drop() => socket.Socket.Abort();

    public ValueTask DisposeAsync() => socket.DisposeAsync();
}

internal sealed class FakeBus : IEventBus
{
    public int Listeners { get; private set; }
    public event Action<int>? Connected;
    public void Publish(object message) { }
    public bool IsWatched(string topic) => false;

    public void PhoneArrives()
    {
        Listeners++;
        Connected?.Invoke(Listeners);
    }

    public void PhoneLeaves() => Listeners--;
}

/// <summary>Its sound is the text itself. It waits when the test holds it.</summary>
internal sealed class FakeSpeaker : ISpeaker
{
    private volatile TaskCompletionSource? _held;
    public IReadOnlyList<VoiceInfo> Voices => [];
    public List<string> Warmed { get; } = [];
    public List<string> Asked { get; } = [];
    public string? FailsOn { get; set; }
    public bool CannotWarm { get; set; }

    public void Hold() => _held = new(TaskCreationOptions.RunContinuationsAsynchronously);
    public void Release()
    {
        var held = _held;
        _held = null;
        held?.SetResult();
    }

    public Task WarmAsync(string voice, CancellationToken ct)
    {
        if (CannotWarm) throw new InvalidOperationException("no voice");
        lock (Warmed) Warmed.Add(voice);
        return Task.CompletedTask;
    }

    public async Task<SpokenAudio?> SpeakAsync(string text, string voice, CancellationToken ct)
    {
        lock (Asked) Asked.Add(text);
        if (_held is { } held) await held.Task.WaitAsync(ct);
        if (text == FailsOn) throw new InvalidOperationException("no voice");
        return new SpokenAudio(System.Text.Encoding.UTF8.GetBytes(text), 24_000);
    }
}
