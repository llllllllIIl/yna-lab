using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Config;
using YnaLab.Bridge.Media;

namespace YnaLab.Bridge.Tests;

public sealed class FakeMedia : IMediaController
{
    public MediaState? State { get; set; }
    public byte[]? Artwork { get; set; }
    public readonly List<MediaCommand> Commands = [];
    public readonly List<TimeSpan> Seeks = [];
    public event Action? Changed;
    public void RaiseChanged() => Changed?.Invoke();
    public Task<MediaState?> GetAsync() => Task.FromResult(State);
    public Task<Artwork?> GetArtworkAsync(string? id)
    {
        var art = Artwork is null ? null : new Artwork(Artwork, "image/jpeg");
        return Task.FromResult(id is null || id == art?.Id ? art : null);
    }
    public Task CommandAsync(MediaCommand c) { Commands.Add(c); return Task.CompletedTask; }
    public Task<bool> SeekAsync(TimeSpan position)
    {
        if (State is not { CanSeek: true }) return Task.FromResult(false);
        Seeks.Add(position);
        return Task.FromResult(true);
    }
}

public sealed class FakeVolume : IVolumeController
{
    public int Master = 78;
    public readonly List<(string App, bool Muted)> MuteCalls = [];
    public int GetMasterPercent() => Master;
    public void SetMasterPercent(int p) => Master = p;
    /// <summary>False: the app is closed, Windows has nothing to mute.</summary>
    public bool AppIsOpen { get; set; } = true;
    public Exception? Failure { get; set; }
    public bool SetAppMuted(string app, bool muted)
    {
        if (Failure is not null) throw Failure;
        if (AppIsOpen) MuteCalls.Add((app, muted));
        return AppIsOpen;
    }
}

public class MediaTests
{
    private static MediaState Song(string title, string artist, string app = "Spotify.exe") =>
        new(title, artist, "Album", 225_000, 134_000, true, false, "off", app, true, AdDetector.IsAd(title, artist));

    [Theory]
    [InlineData("Chrome+ Spotify+", "Spotify")]         // Spotify playing
    [InlineData("Chrome+ Spotify-", "Chrome")]          // something else playing
    [InlineData("Chrome- Spotify- MSEdge-", "Spotify")] // everything paused: Spotify
    [InlineData("Chrome- MSEdge-", "MSEdge")]           // then the last one that was playing (MSEdge here)
    [InlineData("Chrome- Firefox-", "Chrome")]          // then the first
    [InlineData("", null)]
    public void Picker_prefers_what_is_playing(string sessions, string? expected)
    {
        var infos = sessions.Split(' ', StringSplitOptions.RemoveEmptyEntries).Select(s => new SessionInfo(s[..^1], s[^1] == '+')).ToList();
        Assert.Equal(expected, MediaSessionPicker.Pick(infos, lastPlaying: "MSEdge")?.AppId);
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

    [Fact]
    public async Task An_app_that_cannot_be_unmuted_now_is_unmuted_later()
    {
        var media = new FakeMedia { State = Song("Advertisement", "") };
        var volume = new FakeVolume();
        var watcher = new AdMuteWatcher(media, volume, new ConfigStore(Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json")));
        await watcher.TickAsync();

        media.State = Song("Midnight Drive", "Night Owls");
        volume.Failure = new InvalidOperationException("no speakers");
        await watcher.TickAsync();
        (volume.Failure, volume.AppIsOpen) = (null, false);
        await watcher.TickAsync();
        volume.AppIsOpen = true;
        await watcher.TickAsync();
        await watcher.TickAsync();

        Assert.Equal([("Spotify.exe", true), ("Spotify.exe", false)], volume.MuteCalls);
    }

    [Fact]
    public async Task An_ad_whose_sound_starts_late_is_muted_when_it_does()
    {
        var volume = new FakeVolume { AppIsOpen = false };
        var watcher = new AdMuteWatcher(new FakeMedia { State = Song("Advertisement", "") }, volume,
            new ConfigStore(Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json")));
        await watcher.TickAsync();
        volume.AppIsOpen = true;
        await watcher.TickAsync();
        Assert.Equal([("Spotify.exe", true)], volume.MuteCalls);
    }

    /// <summary>Windows remembers a muted app for ever: a bridge killed during an ad has to repair it when it starts again.</summary>
    [Fact]
    public async Task An_app_left_muted_by_a_bridge_that_was_killed_is_unmuted_by_the_next_one()
    {
        var file = Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json");
        var volume = new FakeVolume();
        await new AdMuteWatcher(new FakeMedia { State = Song("Advertisement", "") }, volume, new ConfigStore(file)).TickAsync();

        await new AdMuteWatcher(new FakeMedia(), volume, new ConfigStore(file)).TickAsync();

        Assert.Equal([("Spotify.exe", true), ("Spotify.exe", false)], volume.MuteCalls);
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

    [Fact]
    public async Task Media_state_has_the_new_fields()
    {
        var (app, media, _) = Create();
        using var _app = app;
        media.State = Song("Midnight Drive", "Night Owls") with { ArtworkId = "3f2a", CanSeek = true, CanNext = true };

        var s = await app.CreateAuthorizedClient().GetFromJsonAsync<JsonElement>("/media");

        Assert.Equal("3f2a", s.GetProperty("artworkId").GetString());
        Assert.True(s.GetProperty("canSeek").GetBoolean());
        Assert.True(s.GetProperty("canNext").GetBoolean());
        foreach (var field in new[] { "canPrevious", "canShuffle", "canRepeat" }) Assert.False(s.GetProperty(field).GetBoolean());
    }

    [Fact]
    public async Task Artwork_with_an_id_is_that_picture_and_can_be_kept()
    {
        var (app, media, _) = Create();
        using var _app = app;
        media.Artwork = [1, 2, 3];
        var client = app.CreateAuthorizedClient();

        var right = await client.GetAsync("/media/artwork?id=039058c6f2c0cb49"); // SHA-256 of 1, 2, 3
        Assert.Equal(HttpStatusCode.OK, right.StatusCode);
        Assert.Contains("immutable", right.Headers.CacheControl!.ToString());

        var other = await client.GetAsync("/media/artwork?id=0000000000000000");
        Assert.Equal(HttpStatusCode.NotFound, other.StatusCode);
        Assert.Equal("no-store", other.Headers.CacheControl!.ToString());
        Assert.Equal("no-store", (await client.GetAsync("/media/artwork")).Headers.CacheControl!.ToString());
    }

    [Fact]
    public async Task Seek_moves_the_song_or_is_409()
    {
        var (app, media, _) = Create();
        using var _app = app;
        var client = app.CreateAuthorizedClient();
        Assert.Equal(HttpStatusCode.Conflict, (await client.PostAsJsonAsync("/media/seek", new { positionMs = 63_000 })).StatusCode);

        media.State = Song("Midnight Drive", "Night Owls") with { CanSeek = true };
        Assert.Equal(HttpStatusCode.NoContent, (await client.PostAsJsonAsync("/media/seek", new { positionMs = 63_000 })).StatusCode);
        Assert.Equal(TimeSpan.FromSeconds(63), media.Seeks.Single());
        Assert.Empty(media.Commands);
    }

    private sealed class FakeLauncher : IMusicLauncher
    {
        public readonly List<string> Opened = [];
        public bool HasSpotifyApp { get; set; }
        public void Open(string link) => Opened.Add(link);
    }

    [Theory]
    [InlineData("night owls", "https://open.spotify.com/search/night%20owls", "spotify:search:night%20owls")]
    [InlineData("  AC/DC & amici? #1 ", "https://open.spotify.com/search/AC%2FDC%20%26%20amici%3F%20%231", "spotify:search:AC%2FDC%20%26%20amici%3F%20%231")]
    [InlineData("perché", "https://open.spotify.com/search/perch%C3%A9", "spotify:search:perch%C3%A9")]
    [InlineData("\" & calc.exe", "https://open.spotify.com/search/%22%20%26%20calc.exe", "spotify:search:%22%20%26%20calc.exe")]
    [InlineData("", "https://open.spotify.com/", "spotify:")]
    [InlineData(null, "https://open.spotify.com/", "spotify:")]
    public async Task Open_builds_the_link_itself(string? query, string web, string installed)
    {
        var launcher = new FakeLauncher();
        using var app = new TestApp(s => s.AddSingleton<IMusicLauncher>(launcher));
        var client = app.CreateAuthorizedClient();

        Assert.Equal(HttpStatusCode.NoContent, (await client.PostAsJsonAsync("/media/open", new { query })).StatusCode);
        launcher.HasSpotifyApp = true;
        Assert.Equal(HttpStatusCode.NoContent, (await client.PostAsJsonAsync("/media/open", new { query })).StatusCode);

        Assert.Equal([web, installed], launcher.Opened);
    }

    [Fact]
    public async Task Open_refuses_long_texts_and_control_characters()
    {
        var launcher = new FakeLauncher();
        using var app = new TestApp(s => s.AddSingleton<IMusicLauncher>(launcher));
        var client = app.CreateAuthorizedClient();

        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsJsonAsync("/media/open", new { query = new string('a', 101) })).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsJsonAsync("/media/open", new { query = "a\nb" })).StatusCode);
        Assert.Empty(launcher.Opened);
        Assert.Equal(HttpStatusCode.NoContent, (await client.PostAsJsonAsync("/media/open", new { query = new string('a', 100) })).StatusCode);
    }

    [Fact]
    public async Task Watcher_mutes_as_soon_as_the_ad_starts()
    {
        var media = new FakeMedia { State = Song("Midnight Drive", "Night Owls") };
        var volume = new FakeVolume();
        // Its clock never moves: only the event can wake it up.
        using var watcher = new AdMuteWatcher(media, volume,
            new ConfigStore(Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json")), new FakeTimeProvider());
        await watcher.StartAsync(CancellationToken.None);

        media.State = Song("Advertisement", "");
        await Eventually.TrueAsync(() => { media.RaiseChanged(); return volume.MuteCalls.Count > 0; });

        Assert.Equal(("Spotify.exe", true), volume.MuteCalls[0]);
        await watcher.StopAsync(CancellationToken.None);
    }
}
