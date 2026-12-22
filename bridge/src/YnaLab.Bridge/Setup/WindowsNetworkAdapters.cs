using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace YnaLab.Bridge.Setup;

public sealed class WindowsNetworkAdapters : INetworkAdapters
{
    public IReadOnlyList<NetworkAdapter> Connected()
    {
        var adapters = new List<NetworkAdapter>();
        foreach (var adapter in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (adapter.OperationalStatus != OperationalStatus.Up || adapter.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
            try
            {
                var ip = adapter.GetIPProperties();
                var hasGateway = ip.GatewayAddresses.Any(g =>
                    g.Address.AddressFamily == AddressFamily.InterNetwork && !g.Address.Equals(IPAddress.Any));
                adapters.Add(new NetworkAdapter(adapter.Name, hasGateway, [.. ip.UnicastAddresses.Select(a => a.Address)]));
            }
            catch (NetworkInformationException)
            {
                // Unplugged between the two calls.
            }
        }
        return adapters;
    }
}
