using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using YnaLab.Bridge.Media;
using YnaLab.Bridge.SystemInfo;

namespace YnaLab.Bridge.Tests;

/// <summary>What /ws/events says about the PC is what the other routes say.</summary>
public sealed class PcStateTests
{
    [Fact]
    public async Task Hello_carries_the_same_state_as_the_routes()
    {
        var media = new FakeMedia { State = new MediaState("Notte", "Aria", "Blu", 200_000, 41_000, true, false, "off", "Spotify", true, false, "a1") };
        using var app = new TestApp(s =>
        {
            s.AddSingleton<ISystemStats>(new FakeSystemStats(new StatsSnapshot(14, 42, 8)));
            s.AddSingleton<IMediaController>(media);
            s.AddSingleton<IVolumeController>(new FakeVolume { Master = 31 });
        });
        var http = app.CreateAuthorizedClient();
        await using var phone = await WsClient.ConnectAsync(app, "/ws/events");
        var hello = await phone.ReceiveAsync();

        Assert.Equal((await http.GetFromJsonAsync<JsonElement>("/status")).GetRawText(), hello.GetProperty("status").GetRawText());
        Assert.Equal((await http.GetFromJsonAsync<JsonElement>("/media")).GetRawText(), hello.GetProperty("media").GetRawText());
        Assert.Equal(31, hello.GetProperty("volume").GetInt32());
    }
}
