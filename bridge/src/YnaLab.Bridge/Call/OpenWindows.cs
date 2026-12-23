using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Call;

/// <param name="Title">As in its title bar.</param>
/// <param name="Program">The name that Windows shows for the program.</param>
/// <param name="Front">The one in use.</param>
public sealed record OpenWindow(string Title, string Program, bool Front);

public interface IOpenWindows
{
    /// <summary>The windows that the user can see or bring back from the taskbar, the front one first.</summary>
    IReadOnlyList<OpenWindow> List();
}

public sealed partial class WindowsOpenWindows : IOpenWindows
{
    private const int ExtendedStyle = -20, ToolWindow = 0x80, Owner = 4, Cloaked = 14;

    public IReadOnlyList<OpenWindow> List()
    {
        var front = GetForegroundWindow();
        var found = new List<OpenWindow>();
        EnumWindows((window, _) =>
        {
            if (!IsWindowVisible(window) || GetWindow(window, Owner) != 0 || (GetWindowLong(window, ExtendedStyle) & ToolWindow) != 0) return true;
            if (DwmGetWindowAttribute(window, Cloaked, out var cloaked, sizeof(int)) == 0 && cloaked != 0) return true; // on another desktop, or a sleeping app
            var text = new char[512];
            var length = GetWindowText(window, text, text.Length);
            if (length > 0) found.Add(new OpenWindow(new string(text, 0, length), ProgramOf(window), window == front));
            return true;
        }, 0);
        return found;
    }

    private static string ProgramOf(nint window)
    {
        _ = GetWindowThreadProcessId(window, out var id);
        try
        {
            using var process = Process.GetProcessById((int)id);
            try { return process.MainModule?.FileVersionInfo.FileDescription is { Length: > 0 } name ? name : process.ProcessName; }
            catch (Exception ex) when (ex is Win32Exception or FileNotFoundException) { return process.ProcessName; } // it runs as administrator
        }
        catch (Exception ex) when (ex is ArgumentException or InvalidOperationException)
        {
            return "programma"; // closed in the meantime
        }
    }

    private delegate bool Visit(nint window, nint parameter);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool EnumWindows(Visit visit, nint parameter);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool IsWindowVisible(nint window);

    [LibraryImport("user32.dll", EntryPoint = "GetWindowTextW", StringMarshalling = StringMarshalling.Utf16)]
    private static partial int GetWindowText(nint window, [Out] char[] text, int size);

    [LibraryImport("user32.dll", EntryPoint = "GetWindowLongW")]
    private static partial int GetWindowLong(nint window, int index);

    [LibraryImport("user32.dll")]
    private static partial nint GetWindow(nint window, uint relation);

    [LibraryImport("user32.dll")]
    private static partial nint GetForegroundWindow();

    [LibraryImport("user32.dll")]
    private static partial uint GetWindowThreadProcessId(nint window, out uint process);

    [LibraryImport("dwmapi.dll")]
    private static partial int DwmGetWindowAttribute(nint window, int attribute, out int value, int size);
}
