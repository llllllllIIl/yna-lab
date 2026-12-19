using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using YnaLab.Bridge.Screen;

namespace YnaLab.Bridge.Tests;

public sealed class FakeScreens : IScreens
{
    public List<ScreenInfo> Screens { get; } =
    [
        new(0, "Principale", 0, 0, 2560, 1440, true),
        new(1, "Secondo", 2560, 0, 1280, 1024, false),
    ];

    /// <summary>Fill byte for the next captures; change it to simulate a changed screen.</summary>
    public byte Fill { get; set; } = 0x40;
    public int Captures;

    public IReadOnlyList<ScreenInfo> List() => Screens;

    public Frame Capture(int index)
    {
        if (index < 0 || index >= Screens.Count) throw new ArgumentOutOfRangeException(nameof(index));
        Interlocked.Increment(ref Captures);
        const int w = 16, h = 9;
        var bytes = new byte[w * h * 4];
        Array.Fill(bytes, Fill);
        for (var i = 3; i < bytes.Length; i += 4) bytes[i] = 0xFF;
        return new Frame(bytes, w, h);
    }
}

public class ScreenTests
{
    [Fact]
    public void Scaled_size_keeps_ratio_and_never_upscales()
    {
        Assert.Equal((1280, 720), JpegEncoder.ScaledSize(2560, 1440, 1280));
        Assert.Equal((800, 600), JpegEncoder.ScaledSize(800, 600, 1280));
    }

    [Fact]
    public void Encode_produces_a_readable_jpeg()
    {
        var bgra = new byte[4 * 4 * 4];
        for (var i = 0; i < bgra.Length; i += 4) { bgra[i + 2] = 0xFF; bgra[i + 3] = 0xFF; } // red
        var jpeg = JpegEncoder.Encode(new Frame(bgra, 4, 4), 80, 1280);

        Assert.Equal([0xFF, 0xD8], jpeg[..2]);
        using var img = System.Drawing.Image.FromStream(new MemoryStream(jpeg));
        Assert.Equal((4, 4), (img.Width, img.Height));
    }

    private static TestApp Create(FakeScreens screens) => new(s => s.AddSingleton<IScreens>(screens));

    [Fact]
    public async Task Screens_endpoint_lists_screens()
    {
        using var app = Create(new FakeScreens());
        var list = await app.CreateAuthorizedClient().GetFromJsonAsync<JsonElement[]>("/screens");
        Assert.Equal(2, list!.Length);
        Assert.True(list[0].GetProperty("primary").GetBoolean());
        Assert.Equal(2560, list[1].GetProperty("x").GetInt32());
    }

    [Fact]
    public async Task Snapshot_returns_jpeg_or_404()
    {
        using var app = Create(new FakeScreens());
        var client = app.CreateAuthorizedClient();
        Assert.Equal(HttpStatusCode.NotFound, (await client.GetAsync("/screens/5/snapshot.jpg")).StatusCode);
        var res = await client.GetAsync("/screens/0/snapshot.jpg");
        Assert.Equal("image/jpeg", res.Content.Headers.ContentType!.MediaType);
    }

    [Fact]
    public void Real_screens_can_be_listed_and_captured()
    {
        var screens = new WindowsScreens();
        var list = screens.List();
        Assert.NotEmpty(list);
        Assert.True(list[0].Primary);
        var frame = screens.Capture(0);
        Assert.Equal(list[0].Width, frame.Width);
        Assert.Equal(list[0].Height, frame.Height);
    }
}
