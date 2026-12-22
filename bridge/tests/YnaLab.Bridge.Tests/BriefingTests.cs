using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Chat;
using YnaLab.Bridge.History;

namespace YnaLab.Bridge.Tests;

public class BriefingTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 20, 7, 30, 0, TimeSpan.FromHours(1));

    private static SessionDetail Session(string title, DateTimeOffset updated, params string[] texts) =>
        new(new SessionSummary(Guid.NewGuid().ToString(), "C:\\x", title, updated, texts.Length),
            texts.Select((t, i) => new ChatLine(i % 2 == 0 ? "user" : "assistant", t, updated)).ToList());

    [Fact]
    public void Briefing_is_a_call_mode_that_may_search_the_web()
    {
        Assert.Equal(CallMode.Briefing, CallModes.Parse("call-briefing"));
        Assert.Contains("sveglia", CallModes.SystemPrompt(CallMode.Briefing));
        Assert.Equal("WebSearch", CallModes.FreeTool(CallMode.Briefing));
    }

    [Fact]
    public void Without_chats_it_says_so()
    {
        Assert.Equal("Ieri non ci sono state chat con Claude.", BriefingContext.Build([]));
    }

    [Fact]
    public void Context_is_bounded()
    {
        var many = Enumerable.Range(0, 40).Select(i => Session($"Chat {i}", Now.AddDays(-1), new string('x', 2000))).ToArray();
        Assert.True(BriefingContext.Build(many).Length <= BriefingContext.MaxChars);
    }

    [Fact]
    public async Task Briefing_call_tells_what_was_said_yesterday()
    {
        var runner = new FakeRunner();
        using var app = new TestApp(s => s.AddSingleton<IClaudeRunner>(runner).AddSingleton<TimeProvider>(new FakeTimeProvider(Now)));
        ChatFile Chat(DateTimeOffset at) => new(app.Options.ClaudeProjectsDir, start: at);
        Chat(Now.AddDays(-3)).Human("roba vecchia");
        Chat(Now.AddMinutes(-10)).Human("roba di oggi");
        var acrossMidnight = Chat(Now.AddDays(-1).AddHours(-3));
        acrossMidnight.Human("Sistemiamo lo streaming");
        acrossMidnight.Claude("Fatto, ora funziona");
        acrossMidnight.After(24 * 3600).Human("Ripreso stamattina");

        await using (var ws = await WsClient.ConnectAsync(app, "/ws/chat"))
        {
            await ws.SendAsync(new { type = "user_message", text = "Buongiorno", mode = "call-briefing" });
            await ws.ReceiveTypeAsync("done");
        }

        var run = runner.Runs.Single();
        Assert.Equal(CallMode.Briefing, run.Mode);
        Assert.StartsWith("Chat di ieri con Claude:\n- Sistemiamo lo streaming\n  Utente: Sistemiamo lo streaming\n  Claude: Fatto, ora funziona\n\n", run.Prompt);
        Assert.Contains("Buongiorno", run.Prompt);
        foreach (var other in new[] { "vecchia", "oggi", "stamattina" }) Assert.DoesNotContain(other, run.Prompt);
    }

    [Fact]
    public void Runner_allows_web_search_for_briefing()
    {
        var runner = new ClaudeRunner(new BridgeOptions(), new McpSecret("s"), NullLogger<ClaudeRunner>.Instance);
        var args = runner.BuildArgs(new ClaudeRun("p", null, "C:\\w", CallMode.Briefing)).ToList();
        Assert.Equal("Read,Glob,Grep,WebSearch", args[args.IndexOf("--allowedTools") + 1]);
    }
}
