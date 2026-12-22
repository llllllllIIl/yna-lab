using System.ComponentModel;
using System.Diagnostics;
using System.Reflection.PortableExecutable;
using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Call;

/// <summary>
/// The programs started by a process. To stop the commands that Claude is running without closing what it opened for the
/// user: a program with windows, or anything started by one, is the user's.
/// </summary>
internal static partial class ProcessTree
{
    private readonly record struct Entry(int Id, int Parent);

    /// <summary>The commands (console programs) started by this process and by its commands.</summary>
    public static IReadOnlyList<Process> Commands(Process root)
    {
        var found = new List<Process>();
        var all = Snapshot().ToLookup(e => e.Parent);
        var open = new Queue<Process>([root]);
        while (open.TryDequeue(out var parent))
        {
            foreach (var entry in all[parent.Id])
            {
                if (Command(entry.Id, parent) is not { } child) continue;
                found.Add(child);
                open.Enqueue(child);
            }
        }
        return found;
    }

    private static Process? Command(int id, Process parent)
    {
        Process? child = null;
        try
        {
            child = Process.GetProcessById(id);
            // Windows uses the same numbers again: a child is never older than its parent.
            if (child.StartTime >= parent.StartTime && IsConsole(child) && child.MainWindowHandle == 0) return child;
        }
        catch (Exception ex) when (ex is ArgumentException or InvalidOperationException or Win32Exception or IOException or UnauthorizedAccessException or BadImageFormatException)
        {
            // Gone in the meantime, or not ours to touch.
        }
        child?.Dispose();
        return null;
    }

    private static bool IsConsole(Process process)
    {
        using var file = File.OpenRead(process.MainModule!.FileName);
        using var image = new PEReader(file);
        return image.PEHeaders.PEHeader?.Subsystem == Subsystem.WindowsCui;
    }

    private static List<Entry> Snapshot()
    {
        var entries = new List<Entry>();
        var snapshot = CreateToolhelp32Snapshot(SnapProcess, 0);
        if (snapshot == -1) return entries;
        try
        {
            var entry = new ProcessEntry { Size = Marshal.SizeOf<ProcessEntry>() };
            for (var more = Process32First(snapshot, ref entry); more; more = Process32Next(snapshot, ref entry))
                entries.Add(new Entry(entry.Id, entry.ParentId));
        }
        finally
        {
            CloseHandle(snapshot);
        }
        return entries;
    }

    private const uint SnapProcess = 2;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct ProcessEntry
    {
        public int Size;
        public int Usage;
        public int Id;
        public nint HeapId;
        public int ModuleId;
        public int Threads;
        public int ParentId;
        public int BasePriority;
        public int Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string File;
    }

    [LibraryImport("kernel32.dll", SetLastError = true)]
    private static partial nint CreateToolhelp32Snapshot(uint flags, int process);

    [DllImport("kernel32.dll", EntryPoint = "Process32FirstW", CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool Process32First(nint snapshot, ref ProcessEntry entry);

    [DllImport("kernel32.dll", EntryPoint = "Process32NextW", CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool Process32Next(nint snapshot, ref ProcessEntry entry);

    [LibraryImport("kernel32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool CloseHandle(nint handle);
}
