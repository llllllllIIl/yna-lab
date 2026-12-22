using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace YnaLab.Bridge.SystemInfo;

public interface ISystemActions
{
    void Lock();

    /// <exception cref="InvalidOperationException">Windows refused, for example because one is already scheduled.</exception>
    void Shutdown(int delaySeconds);

    /// <summary>Does nothing when none is scheduled.</summary>
    void CancelShutdown();
    void Sleep();
}

public sealed partial class WindowsSystemActions : ISystemActions
{
    public void Lock()
    {
        if (!LockWorkStation()) throw new InvalidOperationException("Impossibile bloccare lo schermo.");
    }

    public void Shutdown(int delaySeconds)
    {
        var result = RunShutdown("/s", "/t", delaySeconds.ToString());
        if (result is not (null or 0)) throw new InvalidOperationException($"shutdown.exe ended with code {result}.");
    }

    public void CancelShutdown() => RunShutdown("/a");

    /// <summary>Returns when the PC wakes up again.</summary>
    public void Sleep()
    {
        if (!SetSuspendState(false, false, false)) throw new Win32Exception();
    }

    /// <summary>The exit code, or null when Windows takes longer than five seconds.</summary>
    private static int? RunShutdown(params string[] args)
    {
        var psi = new ProcessStartInfo("shutdown.exe") { CreateNoWindow = true, UseShellExecute = false };
        foreach (var a in args) psi.ArgumentList.Add(a);
        using var p = Process.Start(psi)!;
        return p.WaitForExit(5000) ? p.ExitCode : null;
    }

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool LockWorkStation();

    [LibraryImport("powrprof.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetSuspendState(
        [MarshalAs(UnmanagedType.Bool)] bool hibernate,
        [MarshalAs(UnmanagedType.Bool)] bool forceCritical,
        [MarshalAs(UnmanagedType.Bool)] bool disableWakeEvent);
}
