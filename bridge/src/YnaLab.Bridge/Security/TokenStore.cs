using System.Security.Cryptography;
using System.Text;
using YnaLab.Bridge.Config;

namespace YnaLab.Bridge.Security;

/// <summary>Device tokens. Only their SHA-256 hashes are written to disk.</summary>
public sealed class TokenStore(ConfigStore config)
{
    public string Issue(string deviceName)
    {
        var token = Base64UrlEncode(RandomNumberGenerator.GetBytes(32));
        var entry = new DeviceToken(Hash(token), deviceName, DateTimeOffset.UtcNow);
        config.Update(c => c.Tokens.Add(entry));
        return token;
    }

    public bool Validate(string? token)
    {
        if (string.IsNullOrEmpty(token)) return false;
        var candidate = Encoding.ASCII.GetBytes(Hash(token));
        var valid = false;
        foreach (var t in config.Load().Tokens)
        {
            // Check every entry so timing does not reveal which one matched.
            valid |= CryptographicOperations.FixedTimeEquals(candidate, Encoding.ASCII.GetBytes(t.Hash));
        }
        return valid;
    }

    private static string Hash(string token) =>
        Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(token)));

    private static string Base64UrlEncode(byte[] bytes) =>
        Convert.ToBase64String(bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_');
}
