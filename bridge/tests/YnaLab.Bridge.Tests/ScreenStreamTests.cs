using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using YnaLab.Bridge.Screen;

namespace YnaLab.Bridge.Tests;

public sealed class FakeInjector : IInputInjector
{
    public readonly List<string> Calls = [];
    public (int X, int Y) Cursor = (100, 100);
    public (int X, int Y) CursorPosition() => Cursor;
    private void Add(string s) { lock (Calls) Calls.Add(s); }
    public void Move(int x, int y) { Cursor = (x, y); Add($"move {x},{y}"); }
    public void Button(MouseButton b, bool down) => Add($"button {b} {(down ? "down" : "up")}");
    public void Click(int x, int y, MouseButton b, int count = 1) => Add($"click {x},{y} {b} x{count}");
    public void Scroll(int x, int y, int deltaY) => Add($"scroll {x},{y} {deltaY}");
    public void Text(string text) => Add($"text {text}");
    public void Key(string combo) => Add($"key {combo}");
    public string[] Snapshot() { lock (Calls) return [.. Calls]; }
}

public class ScreenStreamTests
{
    private static readonly ScreenInfo Second = new(1, "Secondo", 1920, 0, 1280, 1024, false);

    [Fact]
    public void Normalized_coordinates_map_inside_the_screen()
    {
        Assert.Equal((1920, 0), ScreenMath.ToPixel(Second, 0, 0));
        Assert.Equal((3199, 1023), ScreenMath.ToPixel(Second, 1, 1));
        Assert.Equal((2560, 1023), ScreenMath.ToPixel(Second, double.NaN, 2));
    }

    [Fact]
    public void Key_parser_understands_combos()
    {
        Assert.Equal([VirtualKey.Control, VirtualKey.C], KeyParser.Parse("ctrl+c"));
        Assert.Equal([VirtualKey.Alt, VirtualKey.Tab], KeyParser.Parse("ALT+Tab"));
        Assert.Equal([VirtualKey.F12], KeyParser.Parse("f12"));
        Assert.Equal([VirtualKey.Win, VirtualKey.D], KeyParser.Parse("win+d"));
        Assert.Throws<ArgumentException>(() => KeyParser.Parse("boh"));
    }

    private static (TestApp App, FakeScreens Screens, FakeInjector Input) Create()
    {
        var screens = new FakeScreens();
        var input = new FakeInjector();
        var app = new TestApp(s =>
        {
            s.AddSingleton<IScreens>(screens);
            s.AddSingleton<IInputInjector>(input);
        });
        return (app, screens, input);
    }

    [Fact]
    public async Task Sends_header_then_only_changed_frames()
    {
        var (app, screens, _) = Create();
        using var _app = app;
        await using var ws = await WsClient.ConnectAsync(app, "/ws/screen", "screen=0&fps=20");

        var header = await ws.ReceiveRawAsync();
        Assert.Equal(WebSocketMessageType.Text, header.Type);
        var h = JsonDocument.Parse(header.Data).RootElement;
        Assert.Equal("screen", h.GetProperty("type").GetString());
        Assert.Equal(2560, h.GetProperty("width").GetInt32());

        var first = await ws.ReceiveRawAsync();
        Assert.Equal(WebSocketMessageType.Binary, first.Type);
        Assert.Equal([0xFF, 0xD8], first.Data[..2]);

        // Same picture: nothing more within half a second.
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => ws.ReceiveRawAsync(500));
        Assert.True(screens.Captures >= 2);
    }

    [Fact]
    public async Task Changed_picture_sends_a_new_frame()
    {
        var (app, screens, _) = Create();
        using var _app = app;
        await using var ws = await WsClient.ConnectAsync(app, "/ws/screen", "screen=0&fps=20");
        await ws.ReceiveRawAsync();
        await ws.ReceiveRawAsync();

        screens.Fill = 0x90;

        var next = await ws.ReceiveRawAsync(2000);
        Assert.Equal(WebSocketMessageType.Binary, next.Type);
    }

    [Fact]
    public async Task Touch_and_keyboard_messages_reach_the_injector()
    {
        var (app, _, input) = Create();
        using var _app = app;
        await using var ws = await WsClient.ConnectAsync(app, "/ws/screen", "screen=0");
        await ws.ReceiveRawAsync();

        await ws.SendAsync(new { type = "tap", x = 0.5, y = 0.5 });
        await ws.SendAsync(new { type = "rightclick", x = 0.0, y = 0.0 });
        await ws.SendAsync(new { type = "scroll", x = 0.5, y = 0.5, dy = -3 });
        await ws.SendAsync(new { type = "text", text = "ciao" });
        await ws.SendAsync(new { type = "key", key = "ctrl+c" });

        var deadline = DateTime.UtcNow.AddSeconds(3);
        while (input.Snapshot().Length < 5 && DateTime.UtcNow < deadline) await Task.Delay(20);
        Assert.Equal(
            ["click 1280,720 Left x1", "click 0,0 Right x1", "scroll 1280,720 -3", "text ciao", "key ctrl+c"],
            input.Snapshot());
    }

    [Fact]
    public async Task Unknown_screen_reports_error()
    {
        var (app, _, _) = Create();
        using var _app = app;
        await using var ws = await WsClient.ConnectAsync(app, "/ws/screen", "screen=7");
        var msg = JsonDocument.Parse((await ws.ReceiveRawAsync()).Data).RootElement;
        Assert.Equal("error", msg.GetProperty("type").GetString());
        Assert.Equal("schermo non trovato", msg.GetProperty("message").GetString());
    }
}
