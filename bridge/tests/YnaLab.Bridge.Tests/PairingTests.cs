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
}
