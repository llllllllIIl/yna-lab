using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.DependencyInjection;
using YnaLab.Bridge.Config;
using YnaLab.Bridge.Security;
using YnaLab.Bridge.Setup;
using YnaLab.Bridge.SystemInfo;

namespace YnaLab.Bridge.Tests;

public sealed class FakeAdapters(params NetworkAdapter[] adapters) : INetworkAdapters
{
    public static readonly NetworkAdapter Home = new("Ethernet", true, [IPAddress.Parse("192.168.1.20"), IPAddress.Parse("fe80::1")]);

    public NetworkAdapter[] Adapters { get; set; } = adapters;
    public IReadOnlyList<NetworkAdapter> Connected() => Adapters;
}

/// <summary>/health, /network and what the phone sees when the settings cannot be read.</summary>
public class IdentityTests
{
    private static NetworkAdapter Adapter(string name, bool gateway, params string[] addresses) =>
        new(name, gateway, [.. addresses.Select(IPAddress.Parse)]);

    private static string[] Addresses(params NetworkAdapter[] adapters) =>
        [.. PcAddresses.Of(adapters, "pc-casa.local").Select(a => $"{a.Kind} {a.Host}")];

    [Fact]
    public void Home_network_first_then_name_then_tailscale() =>
        Assert.Equal(["lan 192.168.1.20", "mdns pc-casa.local", "tailscale 100.101.102.103"], Addresses(
            Adapter("Tailscale", false, "100.101.102.103", "fd7a:115c:a1e0::1"),
            Adapter("Ethernet", true, "fe80::1", "192.168.1.20")));

    [Fact]
    public void Iphone_hotspot_is_recognised_by_its_network() =>
        Assert.Equal(["lan 10.0.0.7", "hotspot 172.20.10.5", "mdns pc-casa.local"], Addresses(
            Adapter("Wi-Fi", true, "172.20.10.5"),
            Adapter("Ethernet", true, "10.0.0.7")));

    [Fact]
    public void The_rest_of_172_16_is_an_ordinary_network() =>
        Assert.Equal(["lan 172.20.10.16", "mdns pc-casa.local"], Addresses(Adapter("Wi-Fi", true, "172.20.10.16")));

    [Fact]
    public void Networks_that_lead_nowhere_come_last() =>
        Assert.Equal(["lan 192.168.1.20", "mdns pc-casa.local", "tailscale 100.101.102.103", "lan 172.29.0.1"], Addresses(
            Adapter("vEthernet", false, "172.29.0.1"),
            Adapter("Tailscale", false, "100.101.102.103"),
            Adapter("Ethernet", true, "192.168.1.20")));

    [Fact]
    public void Loopback_link_local_and_public_addresses_are_left_out() =>
        Assert.Empty(Addresses(
            Adapter("Loopback", false, "127.0.0.1", "::1"),
            Adapter("Tailscale", false, "169.254.10.20"),
            Adapter("WAN", true, "8.8.8.8")));

    [Fact]
    public void Away_from_home_there_is_no_local_name() =>
        Assert.Equal(["tailscale 100.101.102.103"], Addresses(Adapter("Tailscale", false, "100.101.102.103")));

    [Fact]
    public void Real_adapters_can_be_read() => Assert.NotNull(new WindowsNetworkAdapters().Connected());

    [Fact]
    public async Task Health_tells_which_pc_this_is()
    {
        using var app = new TestApp();
        var client = app.CreateClient();

        var health = await client.GetFromJsonAsync<JsonElement>("/health");

        Assert.Equal(app.Services.GetRequiredService<ConfigStore>().BridgeId, health.GetProperty("id").GetString());
        Assert.Equal(2, health.GetProperty("api").GetInt32());
        Assert.Equal(Environment.MachineName, health.GetProperty("hostname").GetString());
        Assert.StartsWith("2.", health.GetProperty("version").GetString());
    }

    [Fact]
    public async Task Network_lists_the_addresses_for_a_paired_phone_only()
    {
        using var app = new TestApp(s => s.AddSingleton<INetworkAdapters>(new FakeAdapters(FakeAdapters.Home)));
        Assert.Equal(HttpStatusCode.Unauthorized, (await app.CreateClient().GetAsync("/network")).StatusCode);

        var network = await app.CreateAuthorizedClient().GetFromJsonAsync<JsonElement>("/network");

        Assert.Equal(app.Services.GetRequiredService<ConfigStore>().BridgeId, network.GetProperty("id").GetString());
        Assert.Equal(Environment.MachineName, network.GetProperty("name").GetString());
        Assert.Equal(8765, network.GetProperty("port").GetInt32());
        var first = network.GetProperty("addresses")[0];
        Assert.Equal("192.168.1.20", first.GetProperty("host").GetString());
        Assert.Equal("lan", first.GetProperty("kind").GetString());
        Assert.Equal(PcName.Local, network.GetProperty("addresses")[1].GetProperty("host").GetString());
    }

    [Theory]
    [InlineData("pc-casa.local", true)]
    [InlineData("PC-Casa.local:8765", true)]
    [InlineData("pc-altro.local", false)]
    [InlineData("evil.pc-casa.local", false)]
    [InlineData("pc-casa.local.example.com", false)]
    public void Only_this_pcs_own_local_name_is_accepted(string host, bool allowed) =>
        Assert.Equal(allowed, HostGuard.IsAllowed(new HostString(host), "pc-casa.local"));

    [Fact]
    public async Task The_phone_can_use_the_local_name()
    {
        using var app = new TestApp();
        var request = new HttpRequestMessage(HttpMethod.Get, "/health");
        request.Headers.Host = PcName.Local + ":8765";
        Assert.Equal(HttpStatusCode.OK, (await app.CreateClient().SendAsync(request)).StatusCode);
    }

    [Fact]
    public async Task Unreadable_settings_are_503_and_the_pairing_works_again_afterwards()
    {
        string token;
        string root;
        using (var before = new TestApp())
        {
            token = await before.PairAsync();
            root = Path.Combine(Path.GetTempPath(), "ynalab-tests", Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(root);
            File.Copy(before.Options.ConfigPath, Path.Combine(root, "config.json"));
        }

        using var app = new TestApp(s => s.AddSingleton(new BridgeOptions
        {
            DataDir = root,
            WorkspaceDir = Path.Combine(root, "workspace"),
            ClaudeProjectsDir = Path.Combine(root, "claude-projects"),
            ClaudeSessionsDir = Path.Combine(root, "claude-sessions"),
        }));
        using (new FileStream(Path.Combine(root, "config.json"), FileMode.Open, FileAccess.Read, FileShare.None))
        {
            var refused = await app.CreateClient().GetAsync($"/status?token={token}");
            Assert.Equal(HttpStatusCode.ServiceUnavailable, refused.StatusCode);
            var error = (await refused.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("error").GetString();
            Assert.Contains("impostazioni", error);
            Assert.Equal(HttpStatusCode.ServiceUnavailable, (await app.CreateClient().GetAsync("/health")).StatusCode);
        }

        Assert.Equal(HttpStatusCode.OK, (await app.CreateClient().GetAsync($"/status?token={token}")).StatusCode);
        Directory.Delete(root, true);
    }
}
