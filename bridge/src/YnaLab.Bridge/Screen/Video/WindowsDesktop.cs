using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Screen.Video;

/// <summary>The desktop in front of the user: the normal one, or the secure one of the lock screen and of the confirmations of Windows.</summary>
public sealed partial class WindowsDesktop : IDesktop
{
    public bool IsUsable()
    {
        var d = OpenInputDesktop(0, false, 0x0001 /* DESKTOP_READOBJECTS */);
        if (d == IntPtr.Zero) return false;
        CloseDesktop(d);
        return true;
    }

    public bool IsAdministratorInFront()
    {
        if (Environment.IsPrivilegedProcess) return false;
        GetWindowThreadProcessId(GetForegroundWindow(), out var pid);
        if (pid == 0) return false;
        var p = OpenProcess(0x1000 /* QUERY_LIMITED_INFORMATION */, false, pid);
        if (p == IntPtr.Zero) return false;
        try
        {
            if (!OpenProcessToken(p, 0x0008 /* TOKEN_QUERY */, out var t)) return Marshal.GetLastPInvokeError() == 5;
            try { return GetTokenInformation(t, 20 /* TokenElevation */, out var elevated, 4, out _) && elevated != 0; }
            finally { CloseHandle(t); }
        }
        finally { CloseHandle(p); }
    }

    public (int X, int Y, bool Showing) Pointer()
    {
        var i = new CursorInfo { Size = Marshal.SizeOf<CursorInfo>() };
        return GetCursorInfo(ref i) ? (i.X, i.Y, (i.Flags & 1) != 0) : (0, 0, false);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct CursorInfo { public int Size; public int Flags; public IntPtr Cursor; public int X, Y; }

    [LibraryImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool GetCursorInfo(ref CursorInfo i);
    [LibraryImport("user32.dll", SetLastError = true)] private static partial IntPtr OpenInputDesktop(uint flags, [MarshalAs(UnmanagedType.Bool)] bool inherit, uint access);
    [LibraryImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool CloseDesktop(IntPtr h);
    [LibraryImport("user32.dll")] private static partial IntPtr GetForegroundWindow();
    [LibraryImport("user32.dll")] private static partial uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [LibraryImport("kernel32.dll", SetLastError = true)] private static partial IntPtr OpenProcess(uint access, [MarshalAs(UnmanagedType.Bool)] bool inherit, uint pid);
    [LibraryImport("kernel32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool CloseHandle(IntPtr h);
    [LibraryImport("advapi32.dll", SetLastError = true)] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool OpenProcessToken(IntPtr p, uint access, out IntPtr token);
    [LibraryImport("advapi32.dll", SetLastError = true)] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool GetTokenInformation(IntPtr token, int cls, out int info, int size, out int needed);
}
