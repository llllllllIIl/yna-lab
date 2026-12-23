using YnaLab.Bridge.Events;
using YnaLab.Bridge.Media;

namespace YnaLab.Bridge.SystemInfo;

/// <summary>The answer of GET /status, that /ws/events repeats.</summary>
public sealed record PcStatus(string Hostname, double Cpu, double Ram, double? Gpu, bool Streaming, string? ShutdownAt);

/// <summary>How this PC is doing, for the routes and for the events.</summary>
internal sealed class PcState(ISystemStats stats, IStreamingState streaming, ShutdownState shutdown, IMediaController media, IVolumeController volume) : IPcState
{
    public PcStatus Read()
    {
        var s = stats.Read();
        return new(PcName.Display, s.CpuPercent, s.RamPercent, s.GpuPercent, streaming.IsStreaming, shutdown.At?.ToString("O"));
    }

    object? IPcState.Status() => Read();
    Task<MediaState?> IPcState.MediaAsync() => media.GetAsync();
    int? IPcState.Volume() => volume.GetMasterPercent();
}
