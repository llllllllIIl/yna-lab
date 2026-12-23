using YnaLab.Bridge.Call;

namespace YnaLab.Bridge.Chat;

public enum ClaudeFailureKind { Login, Limit, Network, Missing, Unknown }

/// <summary>Claude Code is not installed on this PC.</summary>
public sealed class ClaudeMissingException() : Exception("Claude Code non è installato su questo PC.");

/// <summary>Why Claude could not answer, in words for the user. The raw text of the error only goes to the log.</summary>
/// <param name="Kind">What happened.</param>
/// <param name="ResetsAt">When the usage limit ends, if known.</param>
/// <param name="Words">A sentence more precise than the usual one.</param>
public sealed record ClaudeFailure(ClaudeFailureKind Kind, DateTimeOffset? ResetsAt = null, string? Words = null)
{
    /// <summary>As in docs/api.md: login, limit, network, missing, unknown.</summary>
    public string Code => Kind.ToString().ToLowerInvariant();

    /// <param name="now">The present time where the user is.</param>
    public string Sentence(DateTimeOffset now) => Words ?? Kind switch
    {
        ClaudeFailureKind.Login => "Claude sul PC ha perso l'accesso. Aprilo e accedi di nuovo.",
        ClaudeFailureKind.Limit when ResetsAt is { } end && end > now => $"Hai finito l'uso di Claude per ora. Torna disponibile {When(end.ToOffset(now.Offset), now)}.",
        ClaudeFailureKind.Limit => "Hai finito l'uso di Claude per ora. Riprova più tardi.",
        ClaudeFailureKind.Network => "Il PC non riesce a raggiungere Claude. Riprova tra un attimo.",
        ClaudeFailureKind.Missing => "Sul PC manca Claude Code.",
        _ => "Qualcosa è andato storto. Me lo ripeti?",
    };

    /// <summary>Reads the words with which Claude Code marks an error.</summary>
    public static ClaudeFailure From(IEnumerable<string?> marks, int? status, DateTimeOffset? resetsAt)
    {
        var words = marks.OfType<string>().ToList();
        bool Has(params string[] parts) => words.Any(w => parts.Any(p => w.Contains(p, StringComparison.OrdinalIgnoreCase)));
        if (Has("authentication", "credential", "oauth", "unauthorized") || status is 401 or 403) return new(ClaudeFailureKind.Login);
        if (Has("rate_limit", "billing", "usage_limit", "credit") || status is 402 or 429) return new(ClaudeFailureKind.Limit, resetsAt);
        if (Has("server_error", "overloaded", "connection", "timeout", "network") || status is 408 or >= 500) return new(ClaudeFailureKind.Network);
        return new(ClaudeFailureKind.Unknown);
    }

    private static string When(DateTimeOffset time, DateTimeOffset now) =>
        $"{SpokenTime.Day(DateOnly.FromDateTime(time.DateTime), DateOnly.FromDateTime(now.DateTime))} {SpokenTime.At(TimeOnly.FromDateTime(time.DateTime))}";
}
