using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using YnaLab.Bridge.Security;

namespace YnaLab.Bridge.Tests;

public class AuthTests
{
    [Fact]
    public async Task Protected_route_without_token_is_401()
    {
        using var app = new TestApp();
        var res = await app.CreateClient().GetAsync("/status");
        Assert.Equal(HttpStatusCode.Unauthorized, res.StatusCode);
    }

    [Fact]
    public async Task Protected_route_with_token_is_not_401()
    {
        using var app = new TestApp();
        var res = await app.CreateAuthorizedClient().GetAsync("/status");
        Assert.NotEqual(HttpStatusCode.Unauthorized, res.StatusCode);
    }

    [Fact]
    public async Task Token_in_query_string_is_accepted()
    {
        using var app = new TestApp();
        var token = await app.PairAsync();
        var res = await app.CreateClient().GetAsync($"/status?token={token}");
        Assert.NotEqual(HttpStatusCode.Unauthorized, res.StatusCode);
    }

    [Fact]
    public async Task Pair_with_wrong_code_is_401_in_italian()
    {
        using var app = new TestApp();
        var code = app.Services.GetRequiredService<PairingService>().CurrentCode == "000000" ? "111111" : "000000";
        var res = await app.CreateClient().PostAsJsonAsync("/pair", new { code, deviceName = "x" });
        Assert.Equal(HttpStatusCode.Unauthorized, res.StatusCode);
        var body = await res.Content.ReadFromJsonAsync<JsonElement>();
        Assert.Equal("codice errato", body.GetProperty("error").GetString());
    }

    [Fact]
    public async Task Remote_public_ip_is_403()
    {
        using var app = new TestApp(remoteIp: IPAddress.Parse("8.8.8.8"));
        var res = await app.CreateClient().GetAsync("/health");
        Assert.Equal(HttpStatusCode.Forbidden, res.StatusCode);
    }

    [Fact]
    public async Task Pairing_page_shows_code_on_loopback_only()
    {
        using var local = new TestApp();
        var html = await local.CreateClient().GetStringAsync("/pairing");
        Assert.Contains(local.Services.GetRequiredService<PairingService>().CurrentCode, html);

        using var lan = new TestApp(remoteIp: IPAddress.Parse("192.168.1.30"));
        var res = await lan.CreateClient().GetAsync("/pairing");
        Assert.Equal(HttpStatusCode.Forbidden, res.StatusCode);
    }
}
