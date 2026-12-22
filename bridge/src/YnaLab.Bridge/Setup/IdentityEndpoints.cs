using YnaLab.Bridge.Config;
using YnaLab.Bridge.SystemInfo;

namespace YnaLab.Bridge.Setup;

/// <summary>Which PC this is and where to find it (docs/api.md, "Pairing").</summary>
public static class IdentityEndpoints
{
    private const int ApiVersion = 2;

    public static void MapIdentity(this WebApplication app, string version)
    {
        app.MapGet("/health", (ConfigStore config) => Results.Ok(new
        {
            name = "YNA Lab",
            version,
            hostname = PcName.Display,
            id = config.BridgeId,
            api = ApiVersion,
        }));

        app.MapGet("/network", (ConfigStore config, INetworkAdapters adapters, BridgeOptions options) => Results.Ok(new
        {
            id = config.BridgeId,
            name = PcName.Display,
            port = options.Port,
            addresses = PcAddresses.Of(adapters.Connected(), PcName.Local),
        }));
    }
}
