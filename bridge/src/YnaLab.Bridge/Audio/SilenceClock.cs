namespace YnaLab.Bridge.Audio;

/// <summary>
/// Decides when a silence packet must leave: every 200 ms while the PC is quiet, so that the phone knows that the
/// link is alive, and at the first tick for a phone that has just arrived.
/// </summary>
internal sealed class SilenceClock(TimeProvider time, long start)
{
    public static readonly TimeSpan Period = TimeSpan.FromMilliseconds(200);

    /// <summary>The sound is flowing but the encoder is late, for example because it is still starting.</summary>
    private static readonly TimeSpan PeriodWhileWaiting = TimeSpan.FromSeconds(1);

    private long _sound = start, _sent = start;
    private volatile bool _newcomer;

    /// <summary>Something was captured until this moment.</summary>
    public void Sound(long until) => _sound = Math.Max(_sound, until);

    /// <summary>The listeners have something until this moment. Called by the encoder's thread too.</summary>
    public void Sent(long until)
    {
        _newcomer = false;
        for (var seen = Interlocked.Read(ref _sent); until > seen;)
        {
            var before = Interlocked.CompareExchange(ref _sent, until, seen);
            if (before == seen) return;
            seen = before;
        }
    }

    public void Newcomer() => _newcomer = true;

    public TimeSpan QuietFor(long now) => time.GetElapsedTime(_sound, now);

    /// <summary>The silence to send now, if it is time for it.</summary>
    public (long From, TimeSpan Length)? Due(long now)
    {
        var from = Interlocked.Read(ref _sent);
        var length = time.GetElapsedTime(from, now);
        var period = _newcomer ? CapturePump.TickPeriod : QuietFor(now) >= Period ? Period : PeriodWhileWaiting;
        if (length < period) return null;
        Sent(now);
        return (from, length);
    }
}
