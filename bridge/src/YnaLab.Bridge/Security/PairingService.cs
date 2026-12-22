using System.Net;
using System.Security.Cryptography;
using System.Text;

namespace YnaLab.Bridge.Security;

public sealed record PairResult(bool Ok, string? Token, string? Error);

/// <summary>The code shown on the PC. Id changes with it and can be told to anybody.</summary>
public sealed record PairingOffer(string Id, string Code, DateTimeOffset ExpiresAt);

public sealed record PairedPhone(string Name, DateTimeOffset At);

/// <summary>
/// Six-digit pairing code. It exists only once the PC has shown it, and ends after ten minutes or one pairing.
/// Five wrong tries lock that phone for five minutes; many wrong tries from different addresses lock everybody.
/// </summary>
public sealed class PairingService(TokenStore tokens, TimeProvider time)
{
    public const int MaxFailures = 5;
    public const int MaxFailuresOverall = 15;
    public static readonly TimeSpan LockDuration = TimeSpan.FromMinutes(5);
    public static readonly TimeSpan CodeLifetime = TimeSpan.FromMinutes(10);

    private readonly Lock _lock = new();
    private readonly FailureLimit _everybody = new(MaxFailuresOverall, LockDuration);
    private readonly Dictionary<IPAddress, FailureLimit> _phones = [];
    private PairingOffer? _offer;
    private PairedPhone? _last;

    public string CurrentCode => Offer().Code;

    /// <summary>The last phone paired since the program started.</summary>
    public PairedPhone? Last
    {
        get { lock (_lock) return _last; }
    }

    /// <summary>The code to show now, a new one if the last has ended.</summary>
    public PairingOffer Offer()
    {
        lock (_lock)
        {
            var now = time.GetUtcNow();
            if (!IsValid(_offer, now)) _offer = new PairingOffer(Guid.NewGuid().ToString("N"), NewCode(), now + CodeLifetime);
            return _offer!;
        }
    }

    public PairResult TryPair(string? code, string? deviceName, IPAddress? from = null)
    {
        var address = (from ?? IPAddress.None).MapToIPv6(); // the same phone may arrive as IPv4 or as IPv4 inside IPv6
        lock (_lock)
        {
            var now = time.GetUtcNow();
            var phone = _phones.GetValueOrDefault(address);
            if (_everybody.IsLocked(now) || phone?.IsLocked(now) == true) return new PairResult(false, null, "bloccato");

            if (!IsValid(_offer, now) || !Same(code ?? "", _offer!.Code))
            {
                foreach (var old in _phones.Where(p => p.Value.IsForgotten(now)).ToList()) _phones.Remove(old.Key);
                if (phone is null) phone = new FailureLimit(MaxFailures, LockDuration);
                phone.Add(now);
                _phones[address] = phone;
                _everybody.Add(now);
                return new PairResult(false, null, "codice errato");
            }

            var name = string.IsNullOrWhiteSpace(deviceName) ? "iPhone" : deviceName.Trim();
            name = name[..Math.Min(name.Length, 60)];
            var token = tokens.Issue(name);
            _phones.Remove(address);
            _offer = null;
            _last = new PairedPhone(name, now);
            return new PairResult(true, token, null);
        }
    }

    private static bool IsValid(PairingOffer? offer, DateTimeOffset now) => offer is not null && now < offer.ExpiresAt;

    private static bool Same(string a, string b) =>
        CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(a), Encoding.UTF8.GetBytes(b));

    private static string NewCode() => RandomNumberGenerator.GetInt32(0, 1_000_000).ToString("D6");
}
