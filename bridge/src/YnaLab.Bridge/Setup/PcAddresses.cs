using System.Net;
using System.Net.Sockets;
using YnaLab.Bridge.Security;

namespace YnaLab.Bridge.Setup;

/// <summary>One way for the phone to reach this PC. Kind: lan, hotspot, mdns or tailscale.</summary>
public sealed record PcAddress(string Host, string Kind);

/// <summary>A connected network adapter. HasGateway: it leads somewhere, unlike the inner networks of virtual machines.</summary>
public sealed record NetworkAdapter(string Name, bool HasGateway, IReadOnlyList<IPAddress> Addresses);

public interface INetworkAdapters
{
    IReadOnlyList<NetworkAdapter> Connected();
}

public static class PcAddresses
{
    private static readonly IPNetwork IphoneHotspot = IPNetwork.Parse("172.20.10.0/28");
    private static readonly IPNetwork Tailscale = IPNetwork.Parse("100.64.0.0/10");
    private static readonly IPNetwork LinkLocal = IPNetwork.Parse("169.254.0.0/16");

    /// <summary>The addresses worth trying, best first: home network, iPhone hotspot, local name, Tailscale, the rest.</summary>
    public static IReadOnlyList<PcAddress> Of(IEnumerable<NetworkAdapter> adapters, string localName)
    {
        var found = adapters
            .SelectMany(adapter => adapter.Addresses.Where(IsReachable).Select(ip => Classify(ip, adapter.HasGateway)))
            .ToList();
        // The local name needs a network shared with the phone: it does not travel through Tailscale.
        if (found.Any(a => a.Address.Kind is "lan" or "hotspot")) found.Add((new PcAddress(localName, "mdns"), 2));
        return [.. found.OrderBy(a => a.Rank).Select(a => a.Address).Distinct()];
    }

    private static bool IsReachable(IPAddress ip) =>
        ip.AddressFamily == AddressFamily.InterNetwork && !IPAddress.IsLoopback(ip) && !LinkLocal.Contains(ip) && NetworkGuard.IsAllowed(ip);

    private static (PcAddress Address, int Rank) Classify(IPAddress ip, bool hasGateway)
    {
        var host = ip.ToString();
        if (Tailscale.Contains(ip)) return (new PcAddress(host, "tailscale"), 3);
        if (IphoneHotspot.Contains(ip)) return (new PcAddress(host, "hotspot"), 1);
        return (new PcAddress(host, "lan"), hasGateway ? 0 : 4);
    }
}
