using YnaLab.Bridge.Media;

namespace YnaLab.Bridge.Tests;

public class PlaybackClockTests
{
    private static readonly DateTimeOffset Start = new(2026, 12, 22, 9, 0, 0, TimeSpan.Zero);
    private static readonly TimeSpan Song = TimeSpan.FromSeconds(225);
    private readonly PlaybackClock _clock = new();

    private static DateTimeOffset At(double seconds) => Start.AddSeconds(seconds);
    private static TimelineReading Line(double position, DateTimeOffset updatedAt) => new(TimeSpan.FromSeconds(position), Song, updatedAt);
    private void Expect(double seconds, double at) => Assert.Equal(seconds, _clock.Position(At(at)).TotalSeconds, 3);

    [Fact]
    public void Counts_from_the_moment_windows_gives()
    {
        _clock.Update(Line(60, At(-10)), playing: true, newSong: true, At(0));
        Expect(70, at: 0);
        Expect(75, at: 5);
    }

    [Fact]
    public void Stops_while_paused_and_goes_on_from_there()
    {
        var line = Line(60, At(0));
        _clock.Update(line, playing: true, newSong: true, At(0));
        _clock.Update(line, playing: false, newSong: false, At(10)); // the player did not send a new position
        Expect(70, at: 100);
        _clock.Update(line, playing: true, newSong: false, At(100));
        Expect(75, at: 105);
    }

    [Theory]
    [InlineData("1601-01-01T00:00:00Z")] // never written by the player
    [InlineData("2026-12-20T09:00:00Z")]
    [InlineData("2026-12-22T08:30:00Z")] // half an hour ago, in a song of less than four minutes
    [InlineData("2026-12-22T11:00:00Z")]
    public void An_impossible_time_does_not_send_the_song_to_its_end(string updatedAt)
    {
        _clock.Update(Line(60, DateTimeOffset.Parse(updatedAt)), playing: true, newSong: true, At(0));
        Expect(60, at: 0);
        Expect(65, at: 5);
    }

    [Fact]
    public void Never_goes_past_the_end()
    {
        _clock.Update(Line(220, At(0)), playing: true, newSong: true, At(0));
        Expect(225, at: 60);
    }

    [Fact]
    public void A_new_song_starts_from_zero_when_windows_still_has_the_old_position()
    {
        var old = Line(0, At(0));
        _clock.Update(old, playing: true, newSong: true, At(0));
        _clock.Update(old, playing: true, newSong: true, At(200));
        Expect(1, at: 201);
    }

    [Fact]
    public void A_position_that_came_just_before_the_new_title_is_kept()
    {
        _clock.Update(Line(0, At(0)), playing: true, newSong: true, At(0));
        var podcast = Line(120, At(50));
        _clock.Update(podcast, playing: true, newSong: false, At(50));
        _clock.Update(podcast, playing: true, newSong: true, At(50.2));
        Expect(121, at: 51);
    }

    [Fact]
    public void Tells_a_jump_from_the_normal_flow()
    {
        Assert.True(_clock.Update(Line(60, At(0)), playing: true, newSong: true, At(0)));
        Assert.False(_clock.Update(Line(65, At(5)), playing: true, newSong: false, At(5)));
        Assert.True(_clock.Update(Line(10, At(6)), playing: true, newSong: false, At(6)));
    }

    [Fact]
    public void Shows_a_seek_at_once()
    {
        _clock.Update(Line(60, At(0)), playing: true, newSong: true, At(0));
        _clock.Seek(TimeSpan.FromSeconds(100), At(1));
        Expect(102, at: 3);
    }

    [Fact]
    public void The_song_does_not_go_on_while_the_pc_sleeps()
    {
        var line = Line(60, At(0));
        _clock.Update(line, playing: true, newSong: true, At(0));
        _clock.Update(line, playing: true, newSong: false, At(5));
        _clock.Update(line, playing: true, newSong: false, At(8 * 3600)); // the first reading after a night
        Expect(75, at: 8 * 3600 + 10);
    }

    [Fact]
    public void Without_a_length_the_count_is_free()
    {
        _clock.Update(new TimelineReading(TimeSpan.Zero, TimeSpan.Zero, At(0)), playing: true, newSong: true, At(0));
        Expect(30, at: 30);
    }
}
