using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Screen;

/// <summary>Monitors via EnumDisplayMonitors, captured with GDI. Coordinates are physical pixels.</summary>
public sealed partial class WindowsScreens : IScreens
{
    static WindowsScreens()
    {
        // Without per-monitor DPI awareness, Windows reports scaled (smaller) sizes and blurs captures.
        try { SetProcessDpiAwarenessContext(-4); } catch { /* older Windows or already set */ }
    }

    public IReadOnlyList<ScreenInfo> List()
    {
        var found = new List<(string Name, Rect Rect, bool Primary)>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (hMonitor, _, _, _) =>
        {
            var info = new MonitorInfoEx { Size = Marshal.SizeOf<MonitorInfoEx>() };
            if (GetMonitorInfo(hMonitor, ref info))
                found.Add((info.DeviceName.TrimEnd('\0'), info.Monitor, (info.Flags & 1) != 0));
            return true;
        }, IntPtr.Zero);

        return found
            .OrderByDescending(m => m.Primary)
            .ThenBy(m => m.Rect.Left)
            .ThenBy(m => m.Rect.Top)
            .Select((m, i) => new ScreenInfo(i, m.Primary ? "Schermo principale" : $"Schermo {i + 1}",
                m.Rect.Left, m.Rect.Top, m.Rect.Right - m.Rect.Left, m.Rect.Bottom - m.Rect.Top, m.Primary))
            .ToList();
    }

    public Frame Capture(int index)
    {
        var screens = List();
        if (index < 0 || index >= screens.Count) throw new ArgumentOutOfRangeException(nameof(index));
        var s = screens[index];

        using var bmp = new Bitmap(s.Width, s.Height, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(bmp))
            g.CopyFromScreen(s.X, s.Y, 0, 0, new Size(s.Width, s.Height), CopyPixelOperation.SourceCopy);

        var bytes = new byte[s.Width * s.Height * 4];
        var data = bmp.LockBits(new Rectangle(0, 0, s.Width, s.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            for (var y = 0; y < s.Height; y++)
                Marshal.Copy(data.Scan0 + y * data.Stride, bytes, y * s.Width * 4, s.Width * 4);
        }
        finally
        {
            bmp.UnlockBits(data);
        }
        return new Frame(bytes, s.Width, s.Height);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct MonitorInfoEx
    {
        public int Size;
        public Rect Monitor;
        public Rect Work;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
    }

    private delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdc, IntPtr rect, IntPtr data);

    [DllImport("user32.dll")]
    private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc callback, IntPtr data);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MonitorInfoEx info);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetProcessDpiAwarenessContext(nint value);
}
