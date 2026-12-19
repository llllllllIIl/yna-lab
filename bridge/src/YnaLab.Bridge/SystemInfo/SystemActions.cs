using System.Diagnostics;
using System.Runtime.InteropServices;

namespace YnaLab.Bridge.SystemInfo;

public interface ISystemActions
{
    void Lock();
    void Shutdown(int delaySeconds);
    void CancelShutdown();
    void Sleep();
}

public sealed partial class WindowsSystemActions : ISystemActions
{
    public void Lock()
    {
        if (!LockWorkStation()) throw new InvalidOperationException("Impossibile bloccare lo schermo.");
    }

    public void Shutdown(int delaySeconds) => RunShutdown("/s", "/t", delaySeconds.ToString());

    public void CancelShutdown() => RunShutdown("/a");

    public void Sleep() => SetSuspendState(false, false, false);

    private static void RunShutdown(params string[] args)
    {
        var psi = new ProcessStartInfo("shutdown.exe") { CreateNoWindow = true, UseShellExecute = false };
        foreach (var a in args) psi.ArgumentList.Add(a);
        using var p = Process.Start(psi)!;
        p.WaitForExit(5000);
    }

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool LockWorkStation();

    [LibraryImport("powrprof.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetSuspendState(
        [MarshalAs(UnmanagedType.Bool)] bool hibernate,
        [MarshalAs(UnmanagedType.Bool)] bool forceCritical,
        [MarshalAs(UnmanagedType.Bool)] bool disableWakeEvent);
}
