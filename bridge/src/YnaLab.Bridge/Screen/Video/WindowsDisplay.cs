using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Screen.Video;

/// <summary>The execution state belongs to a thread, so each request has its own.</summary>
public sealed partial class WindowsDisplay(IInputInjector input) : IDisplay
{
    private const uint Continuous = 0x80000000, System = 1, Display = 2;
    private static readonly TimeSpan Asleep = TimeSpan.FromMinutes(1);

    public IDisposable KeepOn()
    {
        var over = new ManualResetEventSlim();
        new Thread(() =>
        {
            SetThreadExecutionState(Continuous | System | Display);
            over.Wait();
            SetThreadExecutionState(Continuous);
            over.Dispose();
        }) { IsBackground = true, Name = "display-on" }.Start();
        // That keeps a monitor on, only a movement turns it on again. Nobody notices it: the mouse has been still for a while.
        if (IdleTime() > Asleep)
        {
            var (x, y) = input.CursorPosition();
            input.Move(x + 1, y);
            input.Move(x, y);
        }
        return new Request(over);
    }

    private sealed class Request(ManualResetEventSlim over) : IDisposable
    {
        private int _isOver;
        public void Dispose() { if (Interlocked.Exchange(ref _isOver, 1) == 0) over.Set(); }
    }

    private static TimeSpan IdleTime()
    {
        var info = new LastInput { Size = (uint)Marshal.SizeOf<LastInput>() };
        return GetLastInputInfo(ref info) ? TimeSpan.FromMilliseconds(unchecked((uint)Environment.TickCount - info.Time)) : TimeSpan.Zero;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct LastInput { public uint Size, Time; }

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetLastInputInfo(ref LastInput info);

    [LibraryImport("kernel32.dll")]
    private static partial uint SetThreadExecutionState(uint flags);
}
