using System.Net;

namespace YnaLab.Bridge.SystemInfo;

public static class PcName
{
    /// <summary>The name the user sees: "PC-CASA".</summary>
    public static string Display => Environment.MachineName;

    /// <summary>The name Windows answers to with mDNS: "pc-casa.local". Unlike <see cref="Display"/> it is never cut to 15 letters.</summary>
    public static string Local { get; } = Dns.GetHostName().ToLowerInvariant() + ".local";
}
