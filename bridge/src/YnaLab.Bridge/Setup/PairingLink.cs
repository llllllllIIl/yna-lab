using System.Text;

namespace YnaLab.Bridge.Setup;

/// <summary>The text of the QR code (docs/api.md, "Pairing"). It holds the short-lived code, never a token.</summary>
public static class PairingLink
{
    private const int MaxAddresses = 6;

    public static string Build(string id, string name, string code, int port, IReadOnlyList<PcAddress> addresses)
    {
        var link = new StringBuilder("ynalab://pair?v=1")
            .Append("&id=").Append(Uri.EscapeDataString(id))
            .Append("&name=").Append(Uri.EscapeDataString(name))
            .Append("&code=").Append(code)
            .Append("&p=").Append(port);
        foreach (var address in addresses.Take(MaxAddresses)) link.Append("&h=").Append(Uri.EscapeDataString(address.Host));
        return link.ToString();
    }
}
