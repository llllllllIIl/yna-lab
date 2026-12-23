namespace YnaLab.Bridge.SystemInfo;

/// <summary>
/// Suspends the PC a moment after the phone got its answer. One request at a time: Windows returns from the
/// suspension only when the PC wakes up, and a second tap must not send it straight back to sleep.
/// </summary>
public sealed class SleepRequest(ISystemActions actions, TimeProvider time, ILogger<SleepRequest> log)
{
    public static readonly TimeSpan Delay = TimeSpan.FromMilliseconds(800);

    private int _pending;

    public bool IsPending => Volatile.Read(ref _pending) != 0;

    public void Start()
    {
        if (Interlocked.Exchange(ref _pending, 1) == 0) _ = SuspendAsync();
    }

    private async Task SuspendAsync()
    {
        await Task.Delay(Delay, time);
        try
        {
            await Task.Run(actions.Sleep);
        }
        catch (Exception ex)
        {
            log.LogWarning(ex, "The PC could not be suspended");
        }
        finally
        {
            Volatile.Write(ref _pending, 0);
        }
    }
}
