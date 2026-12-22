using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Time.Testing;
using QRCoder;
using YnaLab.Bridge.Config;
using YnaLab.Bridge.Security;
using YnaLab.Bridge.Setup;

namespace YnaLab.Bridge.Tests;

public class PairingPageTests
{
    private readonly FakeTimeProvider _time = new(new DateTimeOffset(2026, 12, 22, 9, 0, 0, TimeSpan.Zero));
    private readonly FakeAdapters _adapters = new(FakeAdapters.Home);

    private TestApp Create(IPAddress? from = null) => new(s =>
    {
        s.AddSingleton<TimeProvider>(_time);
        s.AddSingleton<INetworkAdapters>(_adapters);
    }, from);

    private static async Task<string> StampAsync(HttpClient client) =>
        (await client.GetFromJsonAsync<JsonElement>("/pairing/state")).GetProperty("stamp").GetString()!;

    private static Task<HttpResponseMessage> PairAsync(TestApp app, string deviceName) =>
        app.CreateClient().PostAsJsonAsync("/pair", new { code = app.Services.GetRequiredService<PairingService>().CurrentCode, deviceName });

    [Fact]
    public void Link_has_everything_the_phone_needs()
    {
        PcAddress[] addresses = [new("192.168.1.20", "lan"), new("pc-casa.local", "mdns")];

        Assert.Equal(
            "ynalab://pair?v=1&id=5b0c&name=PC%20di%20casa%20%26%20studio&code=048291&p=8765&h=192.168.1.20&h=pc-casa.local",
            PairingLink.Build("5b0c", "PC di casa & studio", "048291", 8765, addresses));
    }

    [Fact]
    public void Link_carries_at_most_six_addresses()
    {
        var addresses = Enumerable.Range(1, 9).Select(i => new PcAddress($"10.0.0.{i}", "lan")).ToArray();

        var link = PairingLink.Build("5b0c", "PC", "048291", 8765, addresses);

        Assert.Equal(6, Regex.Count(link, "&h="));
        Assert.EndsWith("&h=10.0.0.6", link);
    }

    /// <summary>Draws the picture again from the path and compares it with the code, module by module.</summary>
    [Fact]
    public void Picture_is_the_code_with_its_quiet_zone()
    {
        const string text = "ynalab://pair?v=1&id=5b0c&name=PC&code=048291&p=8765&h=192.168.1.20";
        using var expected = new QRCodeGenerator().CreateQrCode(text, QRCodeGenerator.ECCLevel.M);
        var size = expected.ModuleMatrix.Count;

        var svg = QrSvg.Draw(text, "Codice");

        Assert.Contains($"viewBox=\"0 0 {size} {size}\"", svg);
        var drawn = new bool[size, size];
        foreach (Match run in Regex.Matches(svg, @"M(\d+) (\d+)h(\d+)v1h-\d+z"))
            for (var i = 0; i < int.Parse(run.Groups[3].Value); i++)
                drawn[int.Parse(run.Groups[2].Value), int.Parse(run.Groups[1].Value) + i] = true;
        for (var y = 0; y < size; y++)
            for (var x = 0; x < size; x++)
            {
                Assert.Equal(expected.ModuleMatrix[y][x], drawn[y, x]);
                if (Math.Min(Math.Min(x, y), size - 1 - Math.Max(x, y)) < 4) Assert.False(drawn[y, x]);
            }
    }

    [Fact]
    public async Task Page_shows_code_name_address_and_time_left()
    {
        using var app = Create();
        _ = app.Services.GetRequiredService<PairingService>().CurrentCode;
        _time.Advance(TimeSpan.FromSeconds(78));

        var html = await app.CreateClient().GetStringAsync("/pairing");

        Assert.Contains(app.Services.GetRequiredService<PairingService>().CurrentCode, html);
        Assert.Contains(Environment.MachineName, html);
        Assert.Contains("192.168.1.20", html);
        Assert.Contains("8:42", html);
        Assert.Contains("<svg", html);
    }

    [Fact]
    public async Task Page_uses_nothing_from_outside_and_allows_only_its_own_script()
    {
        using var app = Create();
        var res = await app.CreateClient().GetAsync("/pairing");
        var html = await res.Content.ReadAsStringAsync();

        var policy = res.Headers.GetValues("Content-Security-Policy").Single();
        var nonce = Regex.Match(policy, "script-src 'nonce-([^']+)'").Groups[1].Value;
        Assert.StartsWith("default-src 'none'", policy);
        Assert.DoesNotContain("unsafe", policy);
        Assert.NotEmpty(nonce);
        Assert.Equal(Regex.Count(html, "<(style|script)"), Regex.Count(html, $"<(style|script) nonce=\"{Regex.Escape(nonce)}\""));
        Assert.DoesNotMatch("(src|href)=\"(https?:)?//", html);
        Assert.DoesNotContain(" style=", html); // the policy would block it
        Assert.Equal("no-store", res.Headers.CacheControl!.ToString());

        var again = await app.CreateClient().GetAsync("/pairing");
        Assert.DoesNotContain(nonce, again.Headers.GetValues("Content-Security-Policy").Single());
    }

    [Fact]
    public async Task State_is_the_same_until_something_changes_and_never_tells_the_code()
    {
        using var app = Create();
        var client = app.CreateClient();
        var html = await client.GetStringAsync("/pairing");
        var stamp = await StampAsync(client);

        Assert.Contains($"data-stamp=\"{stamp}\"", html);
        Assert.Equal(stamp, await StampAsync(client));
        Assert.DoesNotContain(app.Services.GetRequiredService<PairingService>().CurrentCode, stamp);

        _time.Advance(PairingService.CodeLifetime);
        var newCode = await StampAsync(client);
        Assert.NotEqual(stamp, newCode);

        _adapters.Adapters = [];
        Assert.NotEqual(newCode, await StampAsync(client));
    }

    [Fact]
    public async Task Pairing_is_confirmed_on_the_page()
    {
        using var app = Create();
        var client = app.CreateClient();
        var stamp = await StampAsync(client);

        await PairAsync(app, "iPhone di <b>Anna</b>");

        Assert.NotEqual(stamp, await StampAsync(client));
        var html = await client.GetStringAsync("/pairing");
        Assert.Contains("iPhone di &lt;b&gt;Anna&lt;/b&gt;", html);
        Assert.DoesNotContain("<b>Anna", html);
        Assert.DoesNotContain(app.Services.GetRequiredService<PairingService>().CurrentCode, html);
    }

    [Fact]
    public async Task Another_phone_can_be_paired_at_once_or_two_minutes_later()
    {
        using var app = Create();
        var client = app.CreateClient();
        await PairAsync(app, "iPhone");
        var pairing = app.Services.GetRequiredService<PairingService>();

        Assert.Contains(pairing.CurrentCode, await client.GetStringAsync("/pairing?altro=1"));
        _time.Advance(TimeSpan.FromMinutes(2));
        Assert.Contains(pairing.CurrentCode, await client.GetStringAsync("/pairing"));
    }

    [Fact]
    public async Task Without_a_network_the_page_says_so_instead_of_showing_a_useless_code()
    {
        _adapters.Adapters = [];
        using var app = Create();

        var html = await app.CreateClient().GetStringAsync("/pairing");

        Assert.Contains("non è collegato a nessuna rete", html);
        Assert.DoesNotContain(app.Services.GetRequiredService<PairingService>().CurrentCode, html);
    }

    [Theory]
    [InlineData("/pairing")]
    [InlineData("/pairing/state")]
    public async Task Only_the_pc_itself_can_look(string path)
    {
        using var lan = Create(IPAddress.Parse("192.168.1.30"));
        Assert.Equal(HttpStatusCode.Forbidden, (await lan.CreateClient().GetAsync(path)).StatusCode);

        using var local = Create();
        var request = new HttpRequestMessage(HttpMethod.Get, path);
        request.Headers.Host = "pc-casa";
        Assert.Equal(HttpStatusCode.Forbidden, (await local.CreateClient().SendAsync(request)).StatusCode);
    }
}
