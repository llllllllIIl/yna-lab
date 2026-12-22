using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Config;
using YnaLab.Bridge.Security;

namespace YnaLab.Bridge.Tests;

public class PairingTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "ynalab-pair", Guid.NewGuid().ToString("N"));
    private string ConfigPath => Path.Combine(_dir, "config.json");

    public void Dispose()
    {
        try { Directory.Delete(_dir, true); } catch { }
    }

    [Fact]
    public void Pair_with_right_code_issues_valid_token_and_rotates_code()
    {
        var tokens = new TokenStore(new ConfigStore(ConfigPath));
        var pairing = new PairingService(tokens, new FakeTimeProvider());
        var code = pairing.CurrentCode;
        Assert.Matches("^[0-9]{6}$", code);

        var result = pairing.TryPair(code, "iPhone");

        Assert.True(result.Ok);
        Assert.True(tokens.Validate(result.Token!));
        Assert.NotEqual(code, pairing.CurrentCode);
        Assert.False(tokens.Validate("not-a-token"));
    }

    [Fact]
    public void Five_wrong_codes_lock_for_five_minutes()
    {
        var time = new FakeTimeProvider();
        var pairing = new PairingService(new TokenStore(new ConfigStore(ConfigPath)), time);
        var wrong = pairing.CurrentCode == "000000" ? "111111" : "000000";

        for (var i = 0; i < 5; i++) Assert.False(pairing.TryPair(wrong, "x").Ok);

        var locked = pairing.TryPair(pairing.CurrentCode, "x");
        Assert.False(locked.Ok);
        Assert.Equal("bloccato", locked.Error);

        time.Advance(TimeSpan.FromMinutes(5));
        Assert.True(pairing.TryPair(pairing.CurrentCode, "x").Ok);
    }

    [Fact]
    public void Tokens_survive_restart_and_are_not_stored_in_clear()
    {
        var token = new TokenStore(new ConfigStore(ConfigPath)).Issue("iPhone");

        var reloaded = new TokenStore(new ConfigStore(ConfigPath));

        Assert.True(reloaded.Validate(token));
        Assert.DoesNotContain(token, File.ReadAllText(ConfigPath));
    }

    private static readonly IPAddress Phone = IPAddress.Parse("192.168.1.30");
    private static readonly IPAddress Stranger = IPAddress.Parse("192.168.1.66");

    private (PairingService Pairing, FakeTimeProvider Time) Create()
    {
        var time = new FakeTimeProvider();
        return (new PairingService(new TokenStore(new ConfigStore(ConfigPath)), time), time);
    }

    private static string Wrong(PairingService pairing) => pairing.CurrentCode == "000000" ? "111111" : "000000";

    [Fact]
    public void Someone_elses_wrong_codes_do_not_lock_my_phone()
    {
        var (pairing, _) = Create();
        for (var i = 0; i < 5; i++) pairing.TryPair(Wrong(pairing), "x", Stranger);

        Assert.Equal("bloccato", pairing.TryPair(pairing.CurrentCode, "x", Stranger).Error);
        Assert.True(pairing.TryPair(pairing.CurrentCode, "iPhone", Phone).Ok);
    }

    [Fact]
    public void An_ipv4_address_is_the_same_phone_when_written_as_ipv6()
    {
        var (pairing, _) = Create();
        for (var i = 0; i < 5; i++) pairing.TryPair(Wrong(pairing), "x", i % 2 == 0 ? Stranger : Stranger.MapToIPv6());

        Assert.Equal("bloccato", pairing.TryPair(Wrong(pairing), "x", Stranger).Error);
    }

    [Fact]
    public void Wrong_codes_from_many_addresses_lock_everybody_for_five_minutes()
    {
        var (pairing, time) = Create();
        for (var i = 0; i < PairingService.MaxFailuresOverall; i++)
            Assert.Equal("codice errato", pairing.TryPair(Wrong(pairing), "x", new IPAddress([10, 0, 0, (byte)i])).Error);

        Assert.Equal("bloccato", pairing.TryPair(pairing.CurrentCode, "iPhone", Phone).Error);
        time.Advance(PairingService.LockDuration);
        Assert.True(pairing.TryPair(pairing.CurrentCode, "iPhone", Phone).Ok);
    }

    [Fact]
    public void Trying_again_while_locked_does_not_make_the_lock_longer()
    {
        var (pairing, time) = Create();
        for (var i = 0; i < 5; i++) pairing.TryPair(Wrong(pairing), "x", Phone);
        time.Advance(TimeSpan.FromMinutes(4));
        pairing.TryPair(Wrong(pairing), "x", Phone);
        time.Advance(TimeSpan.FromMinutes(1));

        Assert.True(pairing.TryPair(pairing.CurrentCode, "iPhone", Phone).Ok);
    }

    [Fact]
    public void Old_mistakes_are_forgotten()
    {
        var (pairing, time) = Create();
        for (var i = 0; i < 4; i++) pairing.TryPair(Wrong(pairing), "x", Phone);
        time.Advance(TimeSpan.FromHours(1));

        Assert.Equal("codice errato", pairing.TryPair(Wrong(pairing), "x", Phone).Error);
        Assert.True(pairing.TryPair(pairing.CurrentCode, "iPhone", Phone).Ok);
    }

    [Fact]
    public void The_code_expires_after_ten_minutes()
    {
        var (pairing, time) = Create();
        var code = pairing.CurrentCode;

        time.Advance(TimeSpan.FromMinutes(10) - TimeSpan.FromSeconds(1));
        Assert.Equal(code, pairing.CurrentCode);

        time.Advance(TimeSpan.FromSeconds(1));
        Assert.Equal("codice errato", pairing.TryPair(code, "iPhone", Phone).Error);
        Assert.NotEqual(code, pairing.CurrentCode);
    }

    [Fact]
    public void A_code_works_once()
    {
        var (pairing, _) = Create();
        var code = pairing.CurrentCode;
        Assert.True(pairing.TryPair(code, "iPhone", Phone).Ok);

        Assert.Equal("codice errato", pairing.TryPair(code, "iPhone", Phone).Error);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("12345")]
    [InlineData("1234567")]
    [InlineData("àààààà")]
    public void Anything_that_is_not_the_code_is_refused(string? text)
    {
        var (pairing, _) = Create();
        _ = pairing.CurrentCode;

        Assert.Equal("codice errato", pairing.TryPair(text, "iPhone", Phone).Error);
    }

    [Fact]
    public async Task Pairing_answers_with_the_pcs_id_and_name()
    {
        using var app = new TestApp();
        var code = app.Services.GetRequiredService<PairingService>().CurrentCode;

        var res = await app.CreateClient().PostAsJsonAsync("/pair", new { code, deviceName = "iPhone" });

        var body = await res.Content.ReadFromJsonAsync<JsonElement>();
        Assert.Equal(app.Services.GetRequiredService<ConfigStore>().BridgeId, body.GetProperty("id").GetString());
        Assert.Equal(Environment.MachineName, body.GetProperty("name").GetString());
        Assert.False(string.IsNullOrEmpty(body.GetProperty("token").GetString()));
    }

    [Fact]
    public async Task Sixth_try_is_429_in_italian()
    {
        using var app = new TestApp();
        var client = app.CreateClient();
        for (var i = 0; i < 5; i++)
            Assert.Equal(HttpStatusCode.Unauthorized, (await client.PostAsJsonAsync("/pair", new { code = "x" })).StatusCode);

        var res = await client.PostAsJsonAsync("/pair", new { code = "x" });

        Assert.Equal(HttpStatusCode.TooManyRequests, res.StatusCode);
        Assert.Equal("troppi tentativi, riprova tra 5 minuti",
            (await res.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("error").GetString());
    }
}
