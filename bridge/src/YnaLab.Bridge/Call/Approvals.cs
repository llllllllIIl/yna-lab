namespace YnaLab.Bridge.Call;

/// <summary>The questions waiting for the user's yes or no. Used by one thread at a time.</summary>
internal sealed class Approvals(MessageLog messages, TimeProvider time, Action<Action> later, CallSession session)
{
    public static readonly TimeSpan Limit = TimeSpan.FromSeconds(120);

    private const string SaidNo = "L'utente ha detto di no. Non è stato fatto niente: non cercare un'altra strada.";
    private const string SaidNothing = "L'utente non ha risposto in tempo. Non è stato fatto niente.";

    private sealed record Open(string Id, string RequestId, string Sentence, Ask Ask, DateTimeOffset ExpiresAt, ITimer Timer);

    private readonly Dictionary<string, Open> _open = [];
    private int _count;

    public void Add(string requestId, string sentence, Ask ask)
    {
        var id = $"p{++_count}";
        var timer = time.CreateTimer(_ => later(() => Resolve(id, "expired")), null, Limit, Timeout.InfiniteTimeSpan);
        var open = new Open(id, requestId, sentence, ask, time.GetUtcNow() + Limit, timer);
        _open[id] = open;
        messages.Add(Describe(open, "permission_request"));
    }

    /// <summary>As the phone needs them after a drop.</summary>
    public IReadOnlyList<object> Pending => _open.Values.Select(o => Describe(o, null)).ToList();

    /// <param name="id">The question.</param>
    /// <param name="outcome">allowed, denied, expired or cancelled.</param>
    public void Resolve(string id, string outcome)
    {
        if (!_open.Remove(id, out var open)) return;
        open.Timer.Dispose();
        session.Answer(open.RequestId, outcome == "allowed", open.Ask.Input, outcome == "expired" ? SaidNothing : SaidNo);
        messages.Add(new { type = "permission_resolved", id, outcome });
    }

    public void Withdraw(string requestId)
    {
        if (_open.Values.FirstOrDefault(o => o.RequestId == requestId) is { } open) Resolve(open.Id, "cancelled");
    }

    public void CancelAll()
    {
        foreach (var id in _open.Keys.ToList()) Resolve(id, "cancelled");
    }

    private static object Describe(Open o, string? type) => type is null
        ? new { id = o.Id, sentence = o.Sentence, question = o.Ask.Question, details = o.Ask.Details, risk = Name(o.Ask.Risk), expiresAt = o.ExpiresAt }
        : new { type, id = o.Id, sentence = o.Sentence, question = o.Ask.Question, details = o.Ask.Details, risk = Name(o.Ask.Risk), expiresAt = o.ExpiresAt };

    private static string Name(Risk risk) => risk.ToString().ToLowerInvariant();
}
