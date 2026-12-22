namespace YnaLab.Bridge.Media;

/// <summary>
/// Where the song is between one Windows update and the next. Players send their position when they like, some
/// with an old or empty timestamp, some not even when they are paused: this clock fills the gaps.
/// </summary>
public sealed class PlaybackClock
{
    private static readonly TimeSpan OldestTimestamp = TimeSpan.FromHours(24);
    private static readonly TimeSpan Tolerance = TimeSpan.FromSeconds(5);
    private static readonly TimeSpan Jump = TimeSpan.FromSeconds(1.5);

    /// <summary>Readings come every few seconds. After a longer silence the PC was asleep, and the song with it.</summary>
    private static readonly TimeSpan Silence = TimeSpan.FromMinutes(1);

    private TimelineReading? _timeline;
    private DateTimeOffset _timelineSeen;
    private TimeSpan _position;
    private DateTimeOffset _at;
    private DateTimeOffset _updated;
    private bool _running;

    public TimeSpan Duration => _timeline?.Duration ?? TimeSpan.Zero;

    /// <summary>True when the position is not where it would have arrived by itself.</summary>
    public bool Update(TimelineReading timeline, bool playing, bool newSong, DateTimeOffset now)
    {
        var expected = _timeline is null ? (TimeSpan?)null : Position(now - _updated > Silence ? _updated : now);
        _updated = now;
        if (timeline != _timeline)
        {
            _timeline = timeline;
            _timelineSeen = now;
            Set(timeline.Position, playing && IsBelievable(timeline, now) ? timeline.UpdatedAt : now);
        }
        else if (newSong && now - _timelineSeen > Tolerance)
        {
            Set(TimeSpan.Zero, now); // the position is still the one of the song before
        }
        else
        {
            Set(expected!.Value, now);
        }
        _running = playing;
        return expected is null || (Position(now) - expected.Value).Duration() > Jump;
    }

    public void Seek(TimeSpan position, DateTimeOffset now) => Set(position, now);

    /// <summary>Nothing is on show any more: the next update is the first one.</summary>
    public void Forget() => _timeline = null;

    public TimeSpan Position(DateTimeOffset now)
    {
        var position = _running && now > _at ? _position + (now - _at) : _position;
        if (Duration > TimeSpan.Zero && position > Duration) return Duration;
        return position < TimeSpan.Zero ? TimeSpan.Zero : position;
    }

    private void Set(TimeSpan position, DateTimeOffset at) => (_position, _at) = (position, at);

    /// <summary>Not in the future, not from another day, and not so old that the song would have ended since.</summary>
    private static bool IsBelievable(TimelineReading timeline, DateTimeOffset now)
    {
        var age = now - timeline.UpdatedAt;
        return age > -Tolerance && age < OldestTimestamp
               && (timeline.Duration <= TimeSpan.Zero || timeline.Position + age <= timeline.Duration + Tolerance);
    }
}
