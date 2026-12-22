using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Audio;

/// <summary>Keeps Windows from sleeping while held. The execution state belongs to a thread, so one thread owns it.</summary>
public sealed partial class WindowsKeepAwake : IKeepAwake
{
    private const uint EsContinuous = 0x80000000, EsSystemRequired = 0x00000001;
    private readonly Lock _lock = new();
    private int _count;
    private ManualResetEventSlim? _release;

    public void Acquire()
    {
        lock (_lock)
        {
            if (_count++ > 0) return;
            var release = _release = new ManualResetEventSlim();
            new Thread(() =>
            {
                SetThreadExecutionState(EsContinuous | EsSystemRequired);
                release.Wait();
                SetThreadExecutionState(EsContinuous);
            }) { IsBackground = true, Name = "keep-awake" }.Start();
        }
    }

    public void Release()
    {
        lock (_lock)
        {
            if (_count == 0 || --_count > 0) return;
            _release?.Set();
            _release = null;
        }
    }

    [LibraryImport("kernel32.dll")]
    private static partial uint SetThreadExecutionState(uint flags);
}
