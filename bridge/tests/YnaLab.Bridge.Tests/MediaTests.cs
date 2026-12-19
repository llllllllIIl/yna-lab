using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using YnaLab.Bridge.Config;
using YnaLab.Bridge.Media;

namespace YnaLab.Bridge.Tests;

public sealed class FakeMedia : IMediaController
{
    public MediaState? State { get; set; }
    public byte[]? Artwork { get; set; }
    public readonly List<MediaCommand> Commands = [];
    public Task<MediaState?> GetAsync() => Task.FromResult(State);
    public Task<Artwork?> GetArtworkAsync() => Task.FromResult(Artwork is null ? null : new Artwork(Artwork, "image/jpeg"));
    public Task CommandAsync(MediaCommand c) { Commands.Add(c); return Task.CompletedTask; }
}

public sealed class FakeVolume : IVolumeController
{
    public int Master = 78;
    public readonly List<(string App, bool Muted)> MuteCalls = [];
    public int GetMasterPercent() => Master;
    public void SetMasterPercent(int p) => Master = p;
    public void SetAppMuted(string app, bool muted) => MuteCalls.Add((app, muted));
}

public class MediaTests
{
    private static MediaState Song(string title, string artist, string app = "Spotify.exe") =>
        new(title, artist, "Album", 225_000, 134_000, true, false, "off", app, true, AdDetector.IsAd(title, artist));

    [Fact]
    public void Picker_prefers_spotify_then_playing()
    {
        Assert.Equal("SpotifyAB.SpotifyMusic!Spotify", MediaSessionPicker.Pick(
            [new SessionInfo("Chrome", true), new SessionInfo("SpotifyAB.SpotifyMusic!Spotify", false)])!.AppId);
        Assert.Equal("MSEdge", MediaSessionPicker.Pick(
            [new SessionInfo("Chrome", false), new SessionInfo("MSEdge", true)])!.AppId);
        Assert.Equal("Chrome", MediaSessionPicker.Pick([new SessionInfo("Chrome", false)])!.AppId);
        Assert.Null(MediaSessionPicker.Pick([]));
    }

    [Theory]
    [InlineData("Advertisement", "", true)]
    [InlineData("Pubblicità", null, true)]
    [InlineData("Song", "Spotify", true)]
    [InlineData("Spotify Free", "x", true)]
    [InlineData("Midnight Drive", "Night Owls", false)]
    [InlineData(null, null, false)]
    public void Ad_detection(string? t, string? a, bool ad) => Assert.Equal(ad, AdDetector.IsAd(t, a));

    [Fact]
    public async Task Watcher_mutes_during_ad_and_unmutes_after()
    {
        var media = new FakeMedia { State = Song("Advertisement", "") };
        var volume = new FakeVolume();
        var config = new ConfigStore(Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json"));
        var watcher = new AdMuteWatcher(media, volume, config);

        await watcher.TickAsync();
        await watcher.TickAsync(); // no second mute while the ad goes on
        media.State = Song("Midnight Drive", "Night Owls");
        await watcher.TickAsync();

        Assert.Equal([("Spotify.exe", true), ("Spotify.exe", false)], volume.MuteCalls);
    }

    [Fact]
    public async Task Watcher_does_nothing_when_ad_mute_is_off()
    {
        var media = new FakeMedia { State = Song("Advertisement", "") };
        var volume = new FakeVolume();
        var config = new ConfigStore(Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json"));
        config.Update(c => c.AdMute = false);

        await new AdMuteWatcher(media, volume, config).TickAsync();

        Assert.Empty(volume.MuteCalls);
    }

    [Fact]
    public async Task Watcher_unmutes_on_stop()
    {
        var media = new FakeMedia { State = Song("Advertisement", "") };
        var volume = new FakeVolume();
        var watcher = new AdMuteWatcher(media, volume, new ConfigStore(Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json")));
        await watcher.TickAsync();

        await watcher.StopAsync(CancellationToken.None);

        Assert.Equal(("Spotify.exe", false), volume.MuteCalls.Last());
    }

    private static (TestApp App, FakeMedia Media, FakeVolume Volume) Create()
    {
        var media = new FakeMedia();
        var volume = new FakeVolume();
        var app = new TestApp(s =>
        {
            s.AddSingleton<IMediaController>(media);
            s.AddSingleton<IVolumeController>(volume);
        });
        return (app, media, volume);
    }

    [Theory]
    [InlineData("play", MediaCommand.Play)]
    [InlineData("pause", MediaCommand.Pause)]
    [InlineData("toggle", MediaCommand.Toggle)]
    [InlineData("next", MediaCommand.Next)]
    [InlineData("previous", MediaCommand.Previous)]
    [InlineData("shuffle", MediaCommand.ToggleShuffle)]
    [InlineData("repeat", MediaCommand.CycleRepeat)]
    public async Task Media_endpoints_map_commands(string path, MediaCommand expected)
    {
        var (app, media, _) = Create();
        using var _app = app;
        var res = await app.CreateAuthorizedClient().PostAsync($"/media/{path}", null);
        Assert.Equal(HttpStatusCode.NoContent, res.StatusCode);
        Assert.Equal(expected, media.Commands.Single());
    }

    [Fact]
    public async Task Unknown_media_command_is_404()
    {
        var (app, _, _) = Create();
        using var _app = app;
        Assert.Equal(HttpStatusCode.NotFound, (await app.CreateAuthorizedClient().PostAsync("/media/explode", null)).StatusCode);
    }

    [Fact]
    public async Task Media_state_and_no_session()
    {
        var (app, media, _) = Create();
        using var _app = app;
        var client = app.CreateAuthorizedClient();
        Assert.Equal(HttpStatusCode.NoContent, (await client.GetAsync("/media")).StatusCode);

        media.State = Song("Midnight Drive", "Night Owls");
        var s = await client.GetFromJsonAsync<JsonElement>("/media");
        Assert.Equal("Midnight Drive", s.GetProperty("title").GetString());
        Assert.Equal(134_000, s.GetProperty("positionMs").GetInt64());
        Assert.False(s.GetProperty("isAd").GetBoolean());
    }

    [Fact]
    public async Task Artwork_returns_image_or_404()
    {
        var (app, media, _) = Create();
        using var _app = app;
        var client = app.CreateAuthorizedClient();
        Assert.Equal(HttpStatusCode.NotFound, (await client.GetAsync("/media/artwork")).StatusCode);

        media.Artwork = [1, 2, 3];
        var res = await client.GetAsync("/media/artwork");
        Assert.Equal("image/jpeg", res.Content.Headers.ContentType!.MediaType);
        Assert.Equal([1, 2, 3], await res.Content.ReadAsByteArrayAsync());
    }

    [Fact]
    public async Task Volume_get_set_and_range()
    {
        var (app, _, volume) = Create();
        using var _app = app;
        var client = app.CreateAuthorizedClient();
        Assert.Equal(78, (await client.GetFromJsonAsync<JsonElement>("/volume")).GetProperty("percent").GetInt32());

        Assert.Equal(HttpStatusCode.NoContent, (await client.PostAsJsonAsync("/volume", new { percent = 40 })).StatusCode);
        Assert.Equal(40, volume.Master);
        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsJsonAsync("/volume", new { percent = 101 })).StatusCode);
    }

    [Fact]
    public async Task Ad_mute_setting_persists()
    {
        var (app, _, _) = Create();
        using var _app = app;
        var client = app.CreateAuthorizedClient();
        Assert.True((await client.GetFromJsonAsync<JsonElement>("/settings")).GetProperty("adMute").GetBoolean());

        await client.PostAsJsonAsync("/settings", new { adMute = false });

        Assert.False((await client.GetFromJsonAsync<JsonElement>("/settings")).GetProperty("adMute").GetBoolean());
        Assert.False(app.Services.GetRequiredService<ConfigStore>().Load().AdMute);
    }
}
