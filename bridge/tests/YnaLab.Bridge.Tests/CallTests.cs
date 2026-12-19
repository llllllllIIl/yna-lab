using System.Net;
using System.Net.Http.Headers;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using ModelContextProtocol.Protocol;
using YnaLab.Bridge.Chat;
using YnaLab.Bridge.Screen;

namespace YnaLab.Bridge.Tests;

public class CallTests
{
    [Theory]
    [InlineData("call-pc", CallMode.Pc)]
    [InlineData("call-phone", CallMode.Phone)]
    [InlineData(null, CallMode.None)]
    [InlineData("boh", CallMode.None)]
    public void Parses_call_mode(string? s, CallMode expected) => Assert.Equal(expected, CallModes.Parse(s));

    [Fact]
    public void Call_prompts_have_common_part_and_mode_part()
    {
        const string common = "Sei in una chiamata vocale con l'utente: quello che scrivi viene letto ad alta voce.";
        Assert.StartsWith(common, CallModes.SystemPrompt(CallMode.Pc));
        Assert.Contains("Non chiudere mai Claude", CallModes.SystemPrompt(CallMode.Pc));
        Assert.Contains("ambigua", CallModes.SystemPrompt(CallMode.Phone));
        Assert.Contains("screenshot", CallModes.SystemPrompt(CallMode.Pc));
        Assert.Contains("phone_screenshot", CallModes.SystemPrompt(CallMode.Phone));
        Assert.Null(CallModes.SystemPrompt(CallMode.None));
    }

    [Fact]
    public void Runner_args_for_pc_call()
    {
        var runner = new ClaudeRunner(new BridgeOptions(), new McpSecret("s"), NullLogger<ClaudeRunner>.Instance);
        var args = runner.BuildArgs(new ClaudeRun("p", null, "C:\\w", CallMode.Pc)).ToList();

        Assert.Contains("--append-system-prompt", args);
        Assert.Equal("Read,Glob,Grep,mcp__ynalab__screenshot", args[args.IndexOf("--allowedTools") + 1]);
        var plain = runner.BuildArgs(new ClaudeRun("p", null, "C:\\w")).ToList();
        Assert.DoesNotContain("--append-system-prompt", plain);
    }

    [Fact]
    public async Task Chat_passes_call_mode_to_runner()
    {
        var runner = new FakeRunner();
        using var app = new TestApp(s => s.AddSingleton<IClaudeRunner>(runner));
        await using var ws = await WsClient.ConnectAsync(app, "/ws/chat");

        await ws.SendAsync(new { type = "user_message", text = "ciao", mode = "call-phone" });
        await ws.ReceiveTypeAsync("done");

        Assert.Equal(CallMode.Phone, runner.Runs.Single().Mode);
    }

    private static (ComputerTools Tools, FakeInjector Input, PhoneFrameStore Phone) Tools()
    {
        var input = new FakeInjector();
        var phone = new PhoneFrameStore(TimeProvider.System);
        return (new ComputerTools(new FakeScreens(), input, phone, new ScreenshotScales()), input, phone);
    }

    [Fact]
    public void Screenshot_returns_image_and_size_text()
    {
        var (tools, _, _) = Tools();
        var result = tools.Screenshot(0);
        Assert.Contains(result.Content, c => c is ImageContentBlock { MimeType: "image/jpeg" });
        Assert.Contains(result.Content, c => c is TextContentBlock t && t.Text.Contains("1280×720"));
    }

    [Fact]
    public void Click_maps_screenshot_pixels_to_screen_pixels()
    {
        var (tools, input, _) = Tools();
        tools.Screenshot(1); // second screen: 1280×1024 at X=2560, shown at full size
        tools.Screenshot(0); // primary: 2560×1440 shown as 1280×720

        tools.Click(640, 360);
        tools.Click(100, 200, screen: 1);

        Assert.Equal(["click 1280,720 Left x1", "click 2660,200 Left x1"], input.Snapshot());
    }

    [Fact]
    public void Click_without_screenshot_explains_what_to_do()
    {
        var (tools, input, _) = Tools();
        var text = tools.Click(10, 10);
        Assert.Contains("screenshot", text);
        Assert.Empty(input.Snapshot());
    }

    [Fact]
    public void Phone_screenshot_without_frames_says_so()
    {
        var (tools, _, _) = Tools();
        var result = tools.PhoneScreenshot();
        var text = Assert.IsType<TextContentBlock>(Assert.Single(result.Content));
        Assert.Equal("Nessuna immagine dall'iPhone: chiedi all'utente di avviare la registrazione schermo.", text.Text);
    }

    [Fact]
    public async Task Phone_frame_upload_rules_and_roundtrip()
    {
        using var app = new TestApp();
        var client = app.CreateAuthorizedClient();
        ByteArrayContent Body(byte[] bytes, string type)
        {
            var c = new ByteArrayContent(bytes);
            c.Headers.ContentType = new MediaTypeHeaderValue(type);
            return c;
        }

        Assert.Equal(HttpStatusCode.RequestEntityTooLarge, (await client.PostAsync("/phone/frame", Body(new byte[3 * 1024 * 1024], "image/jpeg"))).StatusCode);
        Assert.Equal(HttpStatusCode.UnsupportedMediaType, (await client.PostAsync("/phone/frame", Body([1, 2], "text/plain"))).StatusCode);
        Assert.Equal(HttpStatusCode.NoContent, (await client.PostAsync("/phone/frame", Body([0xFF, 0xD8, 0xFF, 0xD9], "image/jpeg"))).StatusCode);

        var latest = app.Services.GetRequiredService<PhoneFrameStore>().Latest;
        Assert.Equal([0xFF, 0xD8, 0xFF, 0xD9], latest!.Value.Jpeg);
    }
}
