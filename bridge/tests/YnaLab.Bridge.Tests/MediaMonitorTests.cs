using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Media;

namespace YnaLab.Bridge.Tests;

/// <summary>A player as Windows shows it. The setters do not raise events: Windows may forget them, tests decide.</summary>
public sealed class FakeSession(string appId) : IMediaSession
{
    public string AppId => appId;
    public bool IsPlaying { get; set; } = true;
    public bool CanSeek { get; set; } = true;
    public TrackReading Track { get; set; } = new("Midnight Drive", "Night Owls", "Città di notte", null);
    public TimelineReading Timeline { get; set; } = new(TimeSpan.Zero, TimeSpan.FromSeconds(225), DateTimeOffset.UnixEpoch);
    public Exception? Failure { get; set; }
    public TaskCompletionSource? Stuck { get; set; }
    public int TrackReads;
    public readonly List<MediaCommand> Commands = [];
    public readonly List<TimeSpan> Seeks = [];

    public PlaybackReading? ReadPlayback() => Failure is null
        ? new PlaybackReading(IsPlaying, false, "off", CanSeek, true, true, true, true)
        : throw Failure;

    public TimelineReading ReadTimeline() => Timeline;

    public async Task<TrackReading> ReadTrackAsync()
    {
        Interlocked.Increment(ref TrackReads);
        if (Stuck is not null) await Stuck.Task;
        return Track;
    }

    public Task<bool> SendAsync(MediaCommand command)
    {
        Commands.Add(command);
        if (command is MediaCommand.Toggle or MediaCommand.Pause or MediaCommand.Play)
            IsPlaying = command == MediaCommand.Play || (command == MediaCommand.Toggle && !IsPlaying);
        return Task.FromResult(true);
    }

    public Task<bool> SeekAsync(TimeSpan position)
    {
        Seeks.Add(position);
        return Task.FromResult(true);
    }
}

public sealed class FakeSessions(params FakeSession[] sessions) : IMediaSessions
{
    public List<FakeSession> Sessions { get; } = [.. sessions];
    public int Resets, Lists;
    public event Action<MediaParts>? Changed;
    public void Raise(MediaParts parts) => Changed?.Invoke(parts);
    public Task<IReadOnlyList<IMediaSession>> ListAsync()
    {
        Interlocked.Increment(ref Lists);
        return Task.FromResult<IReadOnlyList<IMediaSession>>([.. Sessions]);
    }
    public Exception? ResetFailure { get; set; }
    public void Reset()
    {
        Interlocked.Increment(ref Resets);
        if (ResetFailure is not null) throw ResetFailure;
    }
}

public sealed class MediaMonitorTests : IDisposable
{
    private static readonly byte[] CoverA = [0xFF, 0xD8, 0xFF, 1], CoverB = [0xFF, 0xD8, 0xFF, 2];
    private static readonly string IdA = new Artwork(CoverA, "image/jpeg").Id, IdB = new Artwork(CoverB, "image/jpeg").Id;

    private readonly FakeTimeProvider _time = new(new DateTimeOffset(2026, 12, 22, 9, 0, 0, TimeSpan.Zero));
    private readonly FakeSession _spotify = new("Spotify.exe");
    private readonly FakeSessions _windows;
    private readonly MediaMonitor _monitor;

    public MediaMonitorTests()
    {
        _spotify.Timeline = _spotify.Timeline with { UpdatedAt = _time.GetUtcNow() };
        _spotify.Track = _spotify.Track with { Picture = CoverA };
        _windows = new FakeSessions(_spotify);
        _monitor = new MediaMonitor(_windows, _time, NullLogger<MediaMonitor>.Instance);
    }

    public void Dispose() => _monitor.Dispose();

    /// <summary>Waits until the state is like this; the monitor reads Windows on its own thread.</summary>
    private Task ShowsAsync(Func<MediaState?, bool> expected) =>
        Eventually.TrueAsync(() => expected(_monitor.GetAsync().GetAwaiter().GetResult()));

    private void Play(string title, byte[]? cover, string album = "Altro album", MediaParts parts = MediaParts.Track)
    {
        _spotify.Track = new TrackReading(title, "Night Owls", album, cover);
        _windows.Raise(parts);
    }

    [Fact]
    public async Task State_comes_from_memory_and_the_position_goes_on()
    {
        var first = (await _monitor.GetAsync())!;
        var reads = _spotify.TrackReads;
        _time.Advance(TimeSpan.FromSeconds(3));
        var second = (await _monitor.GetAsync())!;

        Assert.Equal("Midnight Drive", first.Title);
        Assert.Equal(0, first.PositionMs);
        Assert.Equal(3_000, second.PositionMs);
        Assert.Equal(225_000, second.DurationMs);
        Assert.True(second is { CanSeek: true, CanNext: true, CanPrevious: true, CanShuffle: true, CanRepeat: true });
        Assert.Equal(reads, _spotify.TrackReads);
    }

    [Fact]
    public async Task Nothing_open_means_no_state()
    {
        _windows.Sessions.Clear();
        Assert.Null(await _monitor.GetAsync());
        Assert.False(await _monitor.SeekAsync(TimeSpan.FromSeconds(1)));
        Assert.Null(await _monitor.GetArtworkAsync(null));
    }

    [Fact]
    public async Task An_event_updates_the_state_and_is_passed_on()
    {
        await _monitor.GetAsync();
        var changes = 0;
        _monitor.Changed += () => Interlocked.Increment(ref changes);

        Play("Neon", CoverB);

        await ShowsAsync(s => s!.Title == "Neon");
        await Eventually.TrueAsync(() => changes > 0);
        Assert.Equal(IdB, (await _monitor.GetAsync())!.ArtworkId);
    }

    [Fact]
    public async Task Position_events_that_say_nothing_new_are_not_passed_on()
    {
        await _monitor.GetAsync();
        var changes = 0;
        _monitor.Changed += () => Interlocked.Increment(ref changes);

        _time.Advance(TimeSpan.FromSeconds(2));
        _spotify.Timeline = _spotify.Timeline with { Position = TimeSpan.FromSeconds(2.1), UpdatedAt = _time.GetUtcNow() };
        _windows.Raise(MediaParts.Timeline);
        await ShowsAsync(s => s!.PositionMs == 2_100);
        Assert.Equal(0, changes);

        _spotify.Timeline = _spotify.Timeline with { Position = TimeSpan.FromSeconds(100) };
        _windows.Raise(MediaParts.Timeline);
        await Eventually.TrueAsync(() => changes == 1);
    }

    [Fact]
    public async Task Without_events_a_slow_poll_repairs_the_state()
    {
        await _monitor.GetAsync();
        _spotify.Track = new TrackReading("Neon", "Night Owls", "Altro album", CoverB);
        _spotify.IsPlaying = false;

        _time.Advance(MediaMonitor.PollInterval);

        await ShowsAsync(s => s is { Title: "Neon", IsPlaying: false });
    }

    [Fact]
    public async Task The_old_cover_is_never_given_to_the_new_song()
    {
        Assert.Equal(IdA, (await _monitor.GetAsync())!.ArtworkId);

        Play("Neon", CoverA); // the title arrives first, the picture is still the one before
        await ShowsAsync(s => s!.Title == "Neon");
        var early = (await _monitor.GetAsync())!;
        Assert.Null(early.ArtworkId);
        Assert.True(early.HasArtwork); // on its way
        var wanted = _monitor.GetArtworkAsync(null);
        Assert.False(wanted.IsCompleted);

        Play("Neon", CoverB);
        Assert.Equal(CoverB, (await wanted.WaitAsync(TimeSpan.FromSeconds(30)))!.Bytes);
        Assert.Equal(IdB, (await _monitor.GetAsync())!.ArtworkId);
    }

    [Fact]
    public async Task Two_songs_can_have_the_same_cover()
    {
        await _monitor.GetAsync();

        Play("Neon", CoverA);
        await ShowsAsync(s => s is { Title: "Neon", ArtworkId: null });
        _time.Advance(MediaMonitor.ArtworkDelay);
        await ShowsAsync(s => s!.ArtworkId == IdA);

        Play("Neon 2", CoverA); // same album: nothing to wait for
        await ShowsAsync(s => s!.Title == "Neon 2");
        Assert.Equal(IdA, (await _monitor.GetAsync())!.ArtworkId);
    }

    [Fact]
    public async Task A_song_without_a_cover_ends_up_without()
    {
        await _monitor.GetAsync();
        Play("Neon", null);
        await ShowsAsync(s => s is { Title: "Neon", HasArtwork: true, ArtworkId: null });

        _time.Advance(MediaMonitor.ArtworkDelay);

        await ShowsAsync(s => s is { HasArtwork: false, ArtworkId: null });
        Assert.Null(await _monitor.GetArtworkAsync(null));
    }

    [Fact]
    public async Task The_cover_before_can_still_be_asked_for_by_its_id()
    {
        await _monitor.GetAsync();
        Play("Neon", CoverB);
        await ShowsAsync(s => s!.ArtworkId == IdB);

        Assert.Equal(CoverA, (await _monitor.GetArtworkAsync(IdA))!.Bytes);
        Assert.Equal(CoverB, (await _monitor.GetArtworkAsync(IdB))!.Bytes);
        Assert.Null(await _monitor.GetArtworkAsync("0000000000000000"));
    }

    [Fact]
    public async Task Commands_go_to_the_player_shown()
    {
        _spotify.IsPlaying = false;
        var edge = new FakeSession("MSEdge");
        _windows.Sessions.Add(edge);

        await _monitor.CommandAsync(MediaCommand.Next);

        Assert.Equal([MediaCommand.Next], edge.Commands);
        Assert.Empty(_spotify.Commands);
    }

    /// <summary>Pause Spotify while a page plays on its own: the next "play" must still go to Spotify.</summary>
    [Fact]
    public async Task A_player_paused_from_the_phone_stays_until_something_else_starts()
    {
        var edge = new FakeSession("MSEdge");
        _windows.Sessions.Add(edge);
        await ShowsAsync(s => s!.SourceApp == "Spotify.exe");

        await _monitor.CommandAsync(MediaCommand.Pause);
        await ShowsAsync(s => s is { SourceApp: "Spotify.exe", IsPlaying: false });
        await _monitor.CommandAsync(MediaCommand.Toggle);
        await ShowsAsync(s => s is { SourceApp: "Spotify.exe", IsPlaying: true });
        await _monitor.CommandAsync(MediaCommand.Pause);

        _windows.Sessions.Add(new FakeSession("Chrome"));
        _windows.Raise(MediaParts.Sessions);
        await ShowsAsync(s => s!.SourceApp != "Spotify.exe");
    }

    [Fact]
    public async Task A_page_that_stops_and_starts_again_counts_as_something_new()
    {
        var edge = new FakeSession("MSEdge");
        _windows.Sessions.Add(edge);
        await _monitor.CommandAsync(MediaCommand.Pause);
        await ShowsAsync(s => s is { SourceApp: "Spotify.exe", IsPlaying: false });

        var polls = _windows.Lists;
        edge.IsPlaying = false;
        _windows.Raise(MediaParts.Playback);
        await Eventually.TrueAsync(() => _windows.Lists > polls);
        await ShowsAsync(s => s!.SourceApp == "Spotify.exe");
        edge.IsPlaying = true;
        await Eventually.TrueAsync(() => { _windows.Raise(MediaParts.Playback); return _monitor.GetAsync().Result!.SourceApp == "MSEdge"; });
    }

    [Fact]
    public async Task Seek_is_kept_inside_the_song_and_shown_at_once()
    {
        await _monitor.GetAsync();

        Assert.True(await _monitor.SeekAsync(TimeSpan.FromSeconds(63)));
        Assert.Equal(63_000, (await _monitor.GetAsync())!.PositionMs);
        Assert.True(await _monitor.SeekAsync(TimeSpan.FromHours(3)));
        Assert.True(await _monitor.SeekAsync(TimeSpan.FromSeconds(-5)));

        Assert.Equal([TimeSpan.FromSeconds(63), TimeSpan.FromSeconds(225), TimeSpan.Zero], _spotify.Seeks);
    }

    [Fact]
    public async Task Seek_is_told_to_who_is_listening()
    {
        await _monitor.GetAsync();
        var told = 0;
        _monitor.Changed += () => Interlocked.Increment(ref told);

        await _monitor.SeekAsync(TimeSpan.FromSeconds(63));

        await Eventually.TrueAsync(() => Volatile.Read(ref told) > 0);
    }

    [Fact]
    public async Task Seek_in_something_without_a_length_does_not_go_back_to_the_start()
    {
        _spotify.Timeline = _spotify.Timeline with { Duration = TimeSpan.Zero };
        await _monitor.GetAsync();

        await _monitor.SeekAsync(TimeSpan.FromSeconds(63));

        Assert.Equal([TimeSpan.FromSeconds(63)], _spotify.Seeks);
    }

    [Fact]
    public async Task Seek_is_refused_when_the_player_cannot()
    {
        _spotify.CanSeek = false;
        Assert.False(await _monitor.SeekAsync(TimeSpan.FromSeconds(63)));
        Assert.Empty(_spotify.Seeks);
    }

    [Fact]
    public async Task A_failure_of_windows_is_forgotten_at_the_next_poll()
    {
        await _monitor.GetAsync();
        _spotify.Failure = new InvalidOperationException("RPC");
        _windows.Raise(MediaParts.Playback);
        await Eventually.TrueAsync(() => _windows.Resets == 1);
        Assert.NotNull(await _monitor.GetAsync()); // one hiccup does not empty the screen

        _time.Advance(MediaMonitor.PollInterval);
        await ShowsAsync(s => s is null);

        _spotify.Failure = null;
        _time.Advance(MediaMonitor.PollInterval);
        await ShowsAsync(s => s is not null);
    }

    [Fact]
    public async Task A_failure_while_starting_again_does_not_end_the_readings()
    {
        _windows.ResetFailure = _spotify.Failure = new InvalidOperationException("RPC");
        Assert.Null(await _monitor.GetAsync().WaitAsync(TimeSpan.FromSeconds(10)));

        _windows.ResetFailure = _spotify.Failure = null;
        _time.Advance(MediaMonitor.PollInterval);
        await ShowsAsync(s => s is not null);
    }

    [Fact]
    public async Task The_same_song_found_again_after_a_failure_keeps_its_place()
    {
        _spotify.Timeline = _spotify.Timeline with { Position = TimeSpan.FromSeconds(60) };
        await _monitor.GetAsync();
        _spotify.Failure = new InvalidOperationException("RPC");
        await Eventually.TrueAsync(() => { _windows.Raise(MediaParts.Playback); return _windows.Resets > 1; });
        await ShowsAsync(s => s is null);
        _time.Advance(TimeSpan.FromSeconds(10));

        _spotify.Failure = null;
        _windows.Raise(MediaParts.All);

        await ShowsAsync(s => s is not null);
        Assert.Equal(70_000, (await _monitor.GetAsync())!.PositionMs);
    }

    [Fact]
    public async Task A_player_that_never_answers_blocks_nobody()
    {
        await _monitor.GetAsync();
        _spotify.Stuck = new TaskCompletionSource();
        var reads = _spotify.TrackReads;
        _windows.Raise(MediaParts.Track);
        await Eventually.TrueAsync(() => _spotify.TrackReads > reads);

        Assert.Equal("Midnight Drive", (await _monitor.GetAsync())!.Title);

        await Eventually.TrueAsync(() => { _time.Advance(MediaMonitor.ReadTimeout); return _windows.Resets > 0; });
        _spotify.Stuck = null;
        Play("Neon", CoverB);
        // A second reading may already hang on the old promise: time has to go on for that one too.
        await ShowsAsync(s => { _time.Advance(MediaMonitor.ReadTimeout); return s?.Title == "Neon"; });
    }

    [Fact]
    public async Task A_listener_that_fails_does_not_stop_the_updates()
    {
        await _monitor.GetAsync();
        _monitor.Changed += () => throw new InvalidOperationException("listener");

        Play("Neon", CoverB);
        await ShowsAsync(s => s!.Title == "Neon");
        Play("Neon 2", CoverA);
        await ShowsAsync(s => s!.Title == "Neon 2");
    }
}

public class ArtworkFormatTests
{
    [Fact]
    public void Jpeg_and_png_pass_as_they_are()
    {
        byte[] jpeg = [0xFF, 0xD8, 0xFF, 0xE0], png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
        Assert.Equal(("image/jpeg", jpeg), (ArtworkFormat.Read(jpeg)!.ContentType, ArtworkFormat.Read(jpeg)!.Bytes));
        Assert.Equal(("image/png", png), (ArtworkFormat.Read(png)!.ContentType, ArtworkFormat.Read(png)!.Bytes));
    }

    [Fact]
    public void Other_pictures_become_png()
    {
        using var bitmap = new System.Drawing.Bitmap(4, 4);
        using var bmp = new MemoryStream();
        bitmap.Save(bmp, System.Drawing.Imaging.ImageFormat.Bmp);

        var art = ArtworkFormat.Read(bmp.ToArray())!;

        Assert.Equal("image/png", art.ContentType);
        Assert.Equal([0x89, 0x50, 0x4E, 0x47], art.Bytes[..4]);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("not a picture")]
    public void What_is_not_a_picture_is_no_cover(string? text) =>
        Assert.Null(ArtworkFormat.Read(text is null ? null : System.Text.Encoding.ASCII.GetBytes(text)));
}
