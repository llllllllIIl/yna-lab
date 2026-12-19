using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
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
    public void Context_lists_only_yesterdays_chats()
    {
        var sessions = new[]
        {
            Session("Ponte PC", Now.AddDays(-1).AddHours(-3), "Sistemiamo lo streaming", "Fatto, ora funziona"),
            Session("Vecchia", Now.AddDays(-3), "roba vecchia"),
            Session("Di oggi", Now.AddMinutes(-10), "roba di oggi"),
        };

        var text = BriefingContext.Build(sessions, Now);

        Assert.Contains("Chat di ieri con Claude:", text);
        Assert.Contains("Ponte PC", text);
        Assert.Contains("Fatto, ora funziona", text);
        Assert.DoesNotContain("Vecchia", text);
        Assert.DoesNotContain("Di oggi", text);
    }

    [Fact]
    public void Without_chats_it_says_so()
    {
        Assert.Equal("Ieri non ci sono state chat con Claude.", BriefingContext.Build([], Now));
    }

    [Fact]
    public void Context_is_bounded()
    {
        var many = Enumerable.Range(0, 40).Select(i => Session($"Chat {i}", Now.AddDays(-1), new string('x', 2000))).ToArray();
        Assert.True(BriefingContext.Build(many, Now).Length <= BriefingContext.MaxChars);
    }

    [Fact]
    public async Task Briefing_call_adds_yesterdays_chats_to_the_prompt()
    {
        var runner = new FakeRunner();
        using var app = new TestApp(s => s.AddSingleton<IClaudeRunner>(runner));
        await using var ws = await WsClient.ConnectAsync(app, "/ws/chat");

        await ws.SendAsync(new { type = "user_message", text = "Buongiorno", mode = "call-briefing" });
        await ws.ReceiveTypeAsync("done");

        Assert.Equal(CallMode.Briefing, runner.Runs.Single().Mode);
        Assert.Contains("Ieri non ci sono state chat con Claude.", runner.Runs.Single().Prompt);
    }

    [Fact]
    public void Runner_allows_web_search_for_briefing()
    {
        var runner = new ClaudeRunner(new BridgeOptions(), new McpSecret("s"), NullLogger<ClaudeRunner>.Instance);
        var args = runner.BuildArgs(new ClaudeRun("p", null, "C:\\w", CallMode.Briefing)).ToList();
        Assert.Equal("Read,Glob,Grep,WebSearch", args[args.IndexOf("--allowedTools") + 1]);
    }
}
