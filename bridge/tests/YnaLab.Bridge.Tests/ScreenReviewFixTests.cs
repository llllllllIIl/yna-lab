using System.Net.WebSockets;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using ModelContextProtocol.Protocol;
using YnaLab.Bridge.Chat;
using YnaLab.Bridge.Screen;

namespace YnaLab.Bridge.Tests;

/// <summary>Regressions for the screen/call review's Important findings.</summary>
public class ScreenReviewFixTests
{
    private static JsonElement Json(string s) => JsonDocument.Parse(s).RootElement;

    [Theory]
    [InlineData("mcp__ynalab__click", """{"x":640,"y":360,"button":"left","screen":1}""", "Clic sinistro a 640,360 sullo schermo 1")]
    [InlineData("mcp__ynalab__click", """{"x":5,"y":6}""", "Clic sinistro a 5,6 sullo schermo 0")]
    [InlineData("mcp__ynalab__click", """{"x":5,"y":6,"count":2}""", "Clic sinistro x2 a 5,6 sullo schermo 0")]
    [InlineData("mcp__ynalab__click", """{"x":"640","y":"360"}""", "Clic sinistro a 640,360 sullo schermo 0")]
    [InlineData("mcp__ynalab__key", """{"combo":"alt+f4"}""", "Premere alt+f4")]
    [InlineData("mcp__ynalab__type_text", """{"text":"ciao mondo"}""", "Scrivere: «ciao mondo»")]
    [InlineData("mcp__ynalab__type_text", """{"text":"dir\nexit"}""", "Scrivere: «dir ⏎ exit»")]
    [InlineData("mcp__ynalab__scroll", """{"x":1,"y":2,"amount":-3}""", "Scorrere di -3 a 1,2 sullo schermo 0")]
    public void Approval_summary_says_what_claude_will_do(string tool, string input, string expected) =>
        Assert.Equal(expected, ToolSummary.Of(tool, Json(input)));

    [Fact]
    public void Long_typed_text_is_shown_whole()
    {
        var text = new string('a', 200) + " fine";
        var s = ToolSummary.Of("mcp__ynalab__type_text", Json($$"""{"text":"{{text}}"}"""));
        Assert.Equal($"Scrivere: «{text}»", s);
    }

    private static (TestApp App, FakeScreens Screens, FakeInjector Input) Create()
    {
        var screens = new FakeScreens();
        var input = new FakeInjector();
        return (new TestApp(s => { s.AddSingleton<IScreens>(screens); s.AddSingleton<IInputInjector>(input); }), screens, input);
    }

    [Fact]
    public async Task Dropped_connection_releases_a_held_mouse_button()
    {
        var (app, _, input) = Create();
        using var _app = app;
        var ws = await WsClient.ConnectAsync(app, "/ws/screen", "screen=0");
        await ws.ReceiveRawAsync();

        await ws.SendAsync(new { type = "down", x = 0.1, y = 0.1 });
        await Task.Delay(100);
        await ws.Socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "bye", CancellationToken.None);

        var deadline = DateTime.UtcNow.AddSeconds(3);
        while (!input.Snapshot().Contains("button Left up") && DateTime.UtcNow < deadline) await Task.Delay(20);
        Assert.Equal("button Left up", input.Snapshot().Last());
    }

    [Fact]
    public async Task Lost_monitor_closes_the_stream_and_ignores_input()
    {
        var (app, screens, input) = Create();
        using var _app = app;
        await using var ws = await WsClient.ConnectAsync(app, "/ws/screen", "screen=1&fps=20");
        await ws.ReceiveRawAsync(); // header
        await ws.ReceiveRawAsync(); // first frame

        screens.Screens.RemoveAt(1);
        JsonElement? error = null;
        for (var i = 0; i < 5 && error is null; i++)
        {
            var (type, data) = await ws.ReceiveRawAsync(2000);
            if (type == WebSocketMessageType.Text) error = JsonDocument.Parse(data).RootElement;
        }
        Assert.Equal("schermo non trovato", error!.Value.GetProperty("message").GetString());
        try { await ws.SendAsync(new { type = "tap", x = 0.5, y = 0.5 }); } catch { /* already closed: fine */ }
        var closed = await Assert.ThrowsAsync<InvalidOperationException>(() => ws.ReceiveRawAsync(2000));
        Assert.Equal("socket closed", closed.Message);
        Assert.Empty(input.Snapshot());
    }

    [Fact]
    public void Pc_call_prompt_names_the_screen_the_user_is_watching()
    {
        var runner = new ClaudeRunner(new BridgeOptions(), new McpSecret("s"), NullLogger<ClaudeRunner>.Instance);
        var args = runner.BuildArgs(new ClaudeRun("p", null, "C:\\w", CallMode.Pc, Screen: 1)).ToList();
        Assert.Contains("L'utente sta guardando lo schermo 1", args[args.IndexOf("--append-system-prompt") + 1]);
    }

    [Fact]
    public async Task Chat_passes_the_watched_screen()
    {
        var runner = new FakeRunner();
        using var app = new TestApp(s => s.AddSingleton<IClaudeRunner>(runner));
        await using var ws = await WsClient.ConnectAsync(app, "/ws/chat");
        await ws.SendAsync(new { type = "user_message", text = "x", mode = "call-pc", screen = 1 });
        await ws.ReceiveTypeAsync("done");
        Assert.Equal(1, runner.Runs.Single().Screen);
    }

    [Fact]
    public void Screenshot_text_lists_available_screens()
    {
        var tools = new ComputerTools(new FakeScreens(), new FakeInjector(), new PhoneFrameStore(TimeProvider.System), new ScreenshotScales());
        var text = tools.Screenshot(0).Content.OfType<TextContentBlock>().Single().Text;
        Assert.Contains("Schermi disponibili: 0, 1", text);
    }
}
