using System.Security.Cryptography;

namespace YnaLab.Bridge.Security;

public sealed record PairResult(bool Ok, string? Token, string? Error);

/// <summary>Six-digit pairing code shown on the PC; five wrong tries lock pairing for five minutes.</summary>
public sealed class PairingService(TokenStore tokens, TimeProvider time)
{
    public const int MaxFailures = 5;
    public static readonly TimeSpan LockDuration = TimeSpan.FromMinutes(5);

    private readonly Lock _lock = new();
    private string _code = NewCode();
    private int _failures;
    private DateTimeOffset? _lockedUntil;

    public string CurrentCode
    {
        get { lock (_lock) return _code; }
    }

    public PairResult TryPair(string? code, string? deviceName)
    {
        lock (_lock)
        {
            var now = time.GetUtcNow();
            if (_lockedUntil is { } until)
            {
                if (now < until) return new PairResult(false, null, "bloccato");
                _lockedUntil = null;
                _failures = 0;
            }

            if (code is null || !CryptographicOperations.FixedTimeEquals(
                    System.Text.Encoding.ASCII.GetBytes(code), System.Text.Encoding.ASCII.GetBytes(_code)))
            {
                if (++_failures >= MaxFailures) _lockedUntil = now + LockDuration;
                return new PairResult(false, null, "codice errato");
            }

            _failures = 0;
            _code = NewCode();
            var name = string.IsNullOrWhiteSpace(deviceName) ? "iPhone" : deviceName.Trim();
            return new PairResult(true, tokens.Issue(name[..Math.Min(name.Length, 60)]), null);
        }
    }

    private static string NewCode() => RandomNumberGenerator.GetInt32(0, 1_000_000).ToString("D6");
}
