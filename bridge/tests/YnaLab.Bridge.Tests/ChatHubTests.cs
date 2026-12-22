using System.Net.WebSockets;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Tests;

public sealed class FakeRunner : IClaudeRunner
{
    public readonly List<ClaudeRun> Runs = [];
    public Func<ClaudeRun, Func<ChatEvent, Task>, CancellationToken, Task> Behavior { get; set; } = async (_, emit, _) =>
    {
        await emit(new SessionStarted("s1"));
        await emit(new AssistantText("Ciao"));
        await emit(new Finished("s1", false));
    };
    public readonly TaskCompletionSource<bool> Cancelled = new(TaskCreationOptions.RunContinuationsAsynchronously);

    public async Task RunAsync(ClaudeRun run, Func<ChatEvent, Task> onEvent, CancellationToken ct)
    {
        lock (Runs) Runs.Add(run);
        ct.Register(() => Cancelled.TrySetResult(true));
        await Behavior(run, onEvent, ct);
    }
}

public class ChatHubTests
{
    private static TestApp Create(FakeRunner runner) => new(s => s.AddSingleton<IClaudeRunner>(runner));

    [Fact]
    public async Task Hub_streams_events_from_runner()
    {
        var runner = new FakeRunner();
        using var app = Create(runner);
        await using var ws = await WsClient.ConnectAsync(app, "/ws/chat");

        await ws.SendAsync(new { type = "user_message", text = "Ciao" });

        var started = await ws.ReceiveAsync();
        Assert.Equal("started", started.GetProperty("type").GetString());
        Assert.Equal("s1", started.GetProperty("sessionId").GetString());
        var text = await ws.ReceiveAsync();
        Assert.Equal("assistant_text", text.GetProperty("type").GetString());
        Assert.Equal("Ciao", text.GetProperty("text").GetString());
        var done = await ws.ReceiveAsync();
        Assert.Equal("done", done.GetProperty("type").GetString());
        Assert.False(done.GetProperty("isError").GetBoolean());
        Assert.Equal(app.Options.WorkspaceDir, runner.Runs.Single().WorkingDir);
        Assert.Null(runner.Runs.Single().ResumeSessionId);
    }

    [Fact]
    public async Task Agenda_is_added_to_prompt()
    {
        var runner = new FakeRunner();
        using var app = Create(runner);
        await using var ws = await WsClient.ConnectAsync(app, "/ws/chat");

        await ws.SendAsync(new
        {
            type = "user_message",
            text = "Pianifica",
            agenda = new[] { new { start = "08:30", end = "09:00", title = "Briefing", priority = false, done = true } },
        });
        await ws.ReceiveTypeAsync("done");

        Assert.StartsWith("Contesto: agenda di oggi dell'utente\n", runner.Runs.Single().Prompt);
    }

    [Fact]
    public async Task Second_message_while_running_gets_busy()
    {
        var release = new TaskCompletionSource();
        var runner = new FakeRunner { Behavior = async (_, emit, _) => { await emit(new SessionStarted("s1")); await release.Task; } };
        using var app = Create(runner);
        await using var ws = await WsClient.ConnectAsync(app, "/ws/chat");

        await ws.SendAsync(new { type = "user_message", text = "uno" });
        await ws.ReceiveTypeAsync("started");
        await ws.SendAsync(new { type = "user_message", text = "due" });

        Assert.Equal("busy", (await ws.ReceiveAsync()).GetProperty("type").GetString());
        release.SetResult();
        Assert.Single(runner.Runs);
    }

    [Fact]
    public async Task Stop_cancels_run()
    {
        var runner = new FakeRunner { Behavior = (_, _, ct) => Task.Delay(Timeout.Infinite, ct) };
        using var app = Create(runner);
        await using var ws = await WsClient.ConnectAsync(app, "/ws/chat");

        await ws.SendAsync(new { type = "user_message", text = "lungo" });
        await Task.Delay(100);
        await ws.SendAsync(new { type = "stop" });

        Assert.True(await runner.Cancelled.Task.WaitAsync(TimeSpan.FromSeconds(5)));
    }

    [Fact]
    public async Task Closing_socket_cancels_run()
    {
        var runner = new FakeRunner { Behavior = (_, _, ct) => Task.Delay(Timeout.Infinite, ct) };
        using var app = Create(runner);
        var ws = await WsClient.ConnectAsync(app, "/ws/chat");

        await ws.SendAsync(new { type = "user_message", text = "lungo" });
        await Task.Delay(100);
        await ws.Socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "bye", CancellationToken.None);

        Assert.True(await runner.Cancelled.Task.WaitAsync(TimeSpan.FromSeconds(5)));
    }

    [Fact]
    public async Task Runner_exception_becomes_error_message()
    {
        var runner = new FakeRunner { Behavior = (_, _, _) => throw new InvalidOperationException("claude non trovato") };
        using var app = Create(runner);
        await using var ws = await WsClient.ConnectAsync(app, "/ws/chat");

        await ws.SendAsync(new { type = "user_message", text = "x" });

        var err = await ws.ReceiveTypeAsync("error");
        Assert.Contains("claude non trovato", err.GetProperty("message").GetString());
    }

    [Fact]
    public async Task Resume_uses_session_cwd()
    {
        var runner = new FakeRunner();
        using var app = Create(runner);
        const string id = "44444444-4444-4444-4444-444444444444";
        var cwd = Path.Combine(app.Root, "progetto");
        Directory.CreateDirectory(cwd);
        var dir = Path.Combine(app.Options.ClaudeProjectsDir, "C--progetto");
        Directory.CreateDirectory(dir);
        await File.WriteAllTextAsync(Path.Combine(dir, id + ".jsonl"),
            JsonSerializer.Serialize(new { type = "user", cwd, message = new { role = "user", content = "ciao" }, timestamp = "2026-12-19T10:00:00Z" }) + "\n");
        await using var ws = await WsClient.ConnectAsync(app, "/ws/chat");

        await ws.SendAsync(new { type = "user_message", text = "continua", sessionId = id });
        await ws.ReceiveTypeAsync("done");

        Assert.Equal(cwd, runner.Runs.Single().WorkingDir);
        Assert.Equal(id, runner.Runs.Single().ResumeSessionId);
        Assert.False(runner.Runs.Single().InCopy);
    }

    [Fact]
    public async Task A_chat_open_on_the_pc_goes_on_in_a_copy()
    {
        using var lab = new ChatLab();
        var chat = lab.ChatInRealFolder();
        chat.Human("Ciao");
        var window = lab.Open(chat, "idle");
        await using var ws = await WsClient.ConnectAsync(lab.App, "/ws/chat");

        await ws.SendAsync(new { type = "user_message", text = "continua", sessionId = chat.Id });
        await ws.ReceiveTypeAsync("done");
        window.Closes();
        await ws.SendAsync(new { type = "user_message", text = "continua", sessionId = chat.Id });
        await ws.ReceiveTypeAsync("done");

        Assert.Equal([true, false], lab.Runner.Runs.Select(r => r.InCopy));
        Assert.All(lab.Runner.Runs, r => Assert.Equal((chat.Id, chat.Cwd), (r.ResumeSessionId, r.WorkingDir)));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void Only_a_copy_leaves_the_file_of_the_session_alone(bool inCopy)
    {
        var runner = new ClaudeRunner(new BridgeOptions(), new McpSecret("s"), NullLogger<ClaudeRunner>.Instance);
        var args = runner.BuildArgs(new ClaudeRun("p", "s1", @"C:\w", InCopy: inCopy)).ToList();
        Assert.Equal("s1", args[args.IndexOf("--resume") + 1]);
        Assert.Equal(inCopy, args.Contains("--fork-session"));
    }
}
