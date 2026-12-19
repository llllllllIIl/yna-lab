using System.Net;
using System.Net.Sockets;

namespace YnaLab.Bridge.Security;

/// <summary>Only the home network, link-local and Tailscale may talk to the bridge.</summary>
public static class NetworkGuard
{
    private static readonly (IPAddress Network, int Prefix)[] Allowed =
    [
        (IPAddress.Parse("127.0.0.0"), 8),
        (IPAddress.Parse("10.0.0.0"), 8),
        (IPAddress.Parse("172.16.0.0"), 12),
        (IPAddress.Parse("192.168.0.0"), 16),
        (IPAddress.Parse("169.254.0.0"), 16),
        (IPAddress.Parse("100.64.0.0"), 10),
        (IPAddress.Parse("::1"), 128),
        (IPAddress.Parse("fd7a:115c:a1e0::"), 48),
        (IPAddress.Parse("fe80::"), 10),
    ];

    public static bool IsAllowed(IPAddress? remote)
    {
        if (remote is null) return false;
        if (remote.IsIPv4MappedToIPv6) remote = remote.MapToIPv4();
        foreach (var (network, prefix) in Allowed)
        {
            if (network.AddressFamily == remote.AddressFamily && InPrefix(remote, network, prefix)) return true;
        }
        return false;
    }

    public static bool IsLoopback(IPAddress? remote) =>
        remote is not null && IPAddress.IsLoopback(remote.IsIPv4MappedToIPv6 ? remote.MapToIPv4() : remote);

    private static bool InPrefix(IPAddress address, IPAddress network, int prefix)
    {
        var a = address.GetAddressBytes();
        var n = network.GetAddressBytes();
        var fullBytes = prefix / 8;
        for (var i = 0; i < fullBytes; i++)
            if (a[i] != n[i]) return false;
        var rest = prefix % 8;
        if (rest == 0) return true;
        var mask = (byte)(0xFF << (8 - rest));
        return (a[fullBytes] & mask) == (n[fullBytes] & mask);
    }
}
