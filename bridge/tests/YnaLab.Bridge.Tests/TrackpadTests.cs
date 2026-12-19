using Microsoft.Extensions.DependencyInjection;
using YnaLab.Bridge.Screen;

namespace YnaLab.Bridge.Tests;

public class TrackpadTests
{
    private static (TestApp App, FakeInjector Input) Create()
    {
        var input = new FakeInjector();
        var app = new TestApp(s => { s.AddSingleton<IScreens>(new FakeScreens()); s.AddSingleton<IInputInjector>(input); });
        return (app, input);
    }

    private static async Task<string[]> WaitFor(FakeInjector input, int count)
    {
        var deadline = DateTime.UtcNow.AddSeconds(3);
        while (input.Snapshot().Length < count && DateTime.UtcNow < deadline) await Task.Delay(20);
        return input.Snapshot();
    }

    [Fact]
    public void Relative_move_is_clamped_to_the_screen()
    {
        var second = new ScreenInfo(1, "Secondo", 2560, 0, 1280, 1024, false);
        Assert.Equal((2600, 50), ScreenMath.MoveBy(second, (2580, 40), 20, 10));
        Assert.Equal((2560, 0), ScreenMath.MoveBy(second, (2580, 40), -500, -500));
        Assert.Equal((3839, 1023), ScreenMath.MoveBy(second, (3800, 1000), 500, 500));
        // cursor currently on another monitor: it is brought onto the chosen one first
        Assert.Equal((2560, 1023), ScreenMath.MoveBy(second, (100, 5000), 0, 0));
    }

    [Fact]
    public async Task Trackpad_messages_move_and_click_at_the_cursor()
    {
        var (app, input) = Create();
        using var _app = app;
        await using var ws = await WsClient.ConnectAsync(app, "/ws/screen", "screen=0");
        await ws.ReceiveRawAsync();

        await ws.SendAsync(new { type = "cursor", dx = 30, dy = -20 });
        await ws.SendAsync(new { type = "click", button = "left", count = 2 });
        await ws.SendAsync(new { type = "click", button = "right" });
        await ws.SendAsync(new { type = "press" });
        await ws.SendAsync(new { type = "release" });
        await ws.SendAsync(new { type = "wheel", dy = -2 });

        Assert.Equal(
            ["move 130,80", "click 130,80 Left x2", "click 130,80 Right x1", "button Left down", "button Left up", "scroll 130,80 -2"],
            await WaitFor(input, 6));
    }
}
