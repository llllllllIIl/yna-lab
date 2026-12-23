using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Events;

internal interface IUserPresence
{
    /// <summary>True if the user is using the PC now and has the Claude app in front.</summary>
    bool IsLookingAtClaude();
}

internal sealed partial class WindowsUserPresence : IUserPresence
{
    private const uint AwayAfterMs = 60_000;

    [StructLayout(LayoutKind.Sequential)]
    private struct LastInput
    {
        public uint Size;
        public uint Time;
    }

    public bool IsLookingAtClaude()
    {
        var input = new LastInput { Size = (uint)Marshal.SizeOf<LastInput>() };
        // Both counters are 32 bits wide and start again from zero together: the difference stays right.
        if (!GetLastInputInfo(ref input) || unchecked((uint)Environment.TickCount - input.Time) > AwayAfterMs) return false;
        if (GetWindowThreadProcessId(GetForegroundWindow(), out var pid) == 0) return false;
        try
        {
            using var process = Process.GetProcessById(pid);
            return process.ProcessName.Equals("claude", StringComparison.OrdinalIgnoreCase);
        }
        catch (Exception e) when (e is ArgumentException or InvalidOperationException or Win32Exception)
        {
            return false; // closed in this moment
        }
    }

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetLastInputInfo(ref LastInput input);

    [LibraryImport("user32.dll")]
    private static partial nint GetForegroundWindow();

    [LibraryImport("user32.dll")]
    private static partial uint GetWindowThreadProcessId(nint window, out int pid);
}
