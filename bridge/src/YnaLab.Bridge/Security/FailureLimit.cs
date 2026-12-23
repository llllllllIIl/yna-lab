namespace YnaLab.Bridge.Security;

/// <summary>Counts wrong tries. Too many of them lock until <paramref name="pause"/> has passed since the last one, then all are forgotten.</summary>
public sealed class FailureLimit(int max, TimeSpan pause)
{
    private int _failures;
    private DateTimeOffset _last;

    public bool IsForgotten(DateTimeOffset now) => _failures == 0 || now - _last >= pause;

    public bool IsLocked(DateTimeOffset now) => _failures >= max && !IsForgotten(now);

    public void Add(DateTimeOffset now)
    {
        _failures = IsForgotten(now) ? 1 : _failures + 1;
        _last = now;
    }
}
