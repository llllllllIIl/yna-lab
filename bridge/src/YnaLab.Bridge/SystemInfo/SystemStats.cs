using System.Diagnostics;
using System.Runtime.InteropServices;

namespace YnaLab.Bridge.SystemInfo;

public sealed record StatsSnapshot(double CpuPercent, double RamPercent, double? GpuPercent);

public interface ISystemStats
{
    StatsSnapshot Read();
}

public sealed record CpuTimes(ulong Idle, ulong Kernel, ulong User);

public static class CpuMath
{
    /// <summary>Kernel time includes idle time, as GetSystemTimes reports it.</summary>
    public static double Usage(CpuTimes prev, CpuTimes curr)
    {
        var idle = curr.Idle - prev.Idle;
        var kernel = curr.Kernel - prev.Kernel;
        var user = curr.User - prev.User;
        var total = kernel + user;
        if (total == 0) return 0;
        var busy = (double)(kernel - idle + user);
        return Math.Round(Math.Clamp(busy / total * 100, 0, 100), 1);
    }
}

/// <summary>Samples CPU, RAM and GPU once a second in the background; Read returns the latest sample.</summary>
public sealed partial class WindowsSystemStats : ISystemStats, IDisposable
{
    private readonly Timer _timer;
    private readonly TimeSpan _pause;
    private readonly Func<double?> _readGpu;
    private CpuTimes? _prevCpu;
    private volatile StatsSnapshot _latest = new(0, 0, null);
    private List<PerformanceCounter>? _gpuCounters;
    private DateTime _gpuRefreshedAt;
    private bool _gpuUnavailable;

    public WindowsSystemStats() : this(null, TimeSpan.FromSeconds(1)) { }

    internal WindowsSystemStats(Func<double?>? readGpu, TimeSpan pause)
    {
        (_readGpu, _pause) = (readGpu ?? ReadGpuPercent, pause);
        _prevCpu = ReadCpuTimes();
        _latest = new StatsSnapshot(0, ReadRamPercent(), null);
        _timer = new Timer(_ => Sample());
        _timer.Change(pause, Timeout.InfiniteTimeSpan);
    }

    public StatsSnapshot Read() => _latest;

    private void Sample()
    {
        try
        {
            var cpu = ReadCpuTimes();
            var cpuPercent = _prevCpu is null ? 0 : CpuMath.Usage(_prevCpu, cpu);
            _prevCpu = cpu;
            _latest = new StatsSnapshot(cpuPercent, ReadRamPercent(), _readGpu());
        }
        catch
        {
            // A failed sample keeps the previous one.
        }
        // One at a time: with the PC at 100 % a sample can take seconds, and a repeating timer would fill all the threads.
        try { _timer.Change(_pause, Timeout.InfiniteTimeSpan); }
        catch (ObjectDisposedException) { }
    }

    private static CpuTimes ReadCpuTimes()
    {
        GetSystemTimes(out var idle, out var kernel, out var user);
        return new CpuTimes(idle, kernel, user);
    }

    private static double ReadRamPercent()
    {
        var status = new MemoryStatusEx { Length = (uint)Marshal.SizeOf<MemoryStatusEx>() };
        return GlobalMemoryStatusEx(ref status) ? status.MemoryLoad : 0;
    }

    private double? ReadGpuPercent()
    {
        if (_gpuUnavailable) return null;
        try
        {
            if (_gpuCounters is null || DateTime.UtcNow - _gpuRefreshedAt > TimeSpan.FromSeconds(10))
            {
                _gpuCounters?.ForEach(c => c.Dispose());
                var category = new PerformanceCounterCategory("GPU Engine");
                _gpuCounters = category.GetInstanceNames()
                    .Where(n => n.EndsWith("engtype_3D", StringComparison.OrdinalIgnoreCase))
                    .Select(n => new PerformanceCounter("GPU Engine", "Utilization Percentage", n, readOnly: true))
                    .ToList();
                _gpuRefreshedAt = DateTime.UtcNow;
                _gpuCounters.ForEach(c => c.NextValue()); // first read primes the counter
                return _latest.GpuPercent;
            }
            var sum = 0.0;
            foreach (var c in _gpuCounters)
            {
                try { sum += c.NextValue(); } catch (InvalidOperationException) { /* process exited */ }
            }
            return Math.Round(Math.Clamp(sum, 0, 100), 1);
        }
        catch (InvalidOperationException)
        {
            _gpuUnavailable = true;
            return null;
        }
    }

    public void Dispose()
    {
        _timer.Dispose();
        _gpuCounters?.ForEach(c => c.Dispose());
    }

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetSystemTimes(out ulong idle, out ulong kernel, out ulong user);

    [StructLayout(LayoutKind.Sequential)]
    private struct MemoryStatusEx
    {
        public uint Length;
        public uint MemoryLoad;
        public ulong TotalPhys, AvailPhys, TotalPageFile, AvailPageFile, TotalVirtual, AvailVirtual, AvailExtendedVirtual;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GlobalMemoryStatusEx(ref MemoryStatusEx buffer);
}
