using System.Net;

namespace YnaLab.Bridge.Security;

/// <summary>
/// Blocks DNS rebinding: a web page whose domain is made to point at this PC still sends its own domain
/// as Host. Accepted: IP addresses, localhost, single-label names (the PC's name, Tailscale short names),
/// this PC's own mDNS name and Tailscale MagicDNS names (*.ts.net).
/// </summary>
public static class HostGuard
{
    /// <param name="localName">This PC's own ".local" name. No other one: anybody on the network can announce those.</param>
    public static bool IsAllowed(HostString host, string localName)
    {
        if (!host.HasValue) return false;
        var name = host.Host.Trim('[', ']');
        if (IPAddress.TryParse(name, out _)) return true;
        if (name.Equals("localhost", StringComparison.OrdinalIgnoreCase)) return true;
        if (!name.Contains('.')) return true;
        return name.Equals(localName, StringComparison.OrdinalIgnoreCase)
               || name.EndsWith(".ts.net", StringComparison.OrdinalIgnoreCase);
    }

    public static bool IsLocalhost(HostString host)
    {
        var name = host.Host.Trim('[', ']');
        return name.Equals("localhost", StringComparison.OrdinalIgnoreCase)
               || (IPAddress.TryParse(name, out var ip) && IPAddress.IsLoopback(ip));
    }
}
