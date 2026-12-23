using System.Text.Json.Nodes;

namespace YnaLab.Bridge.Call;

/// <param name="Allow">The user said yes.</param>
/// <param name="Input">Exactly what to do, after a yes.</param>
/// <param name="Message">Why not, for Claude.</param>
internal sealed record UserAnswer(bool Allow, JsonObject? Input, string? Message)
{
    public static readonly UserAnswer None = new(false, null, "Interrotto. Non è stato fatto niente.");
}

/// <summary>The questions waiting for the user's yes or no. Used by one thread at a time.</summary>
internal sealed class Approvals(MessageLog messages, TimeProvider time, Action<Action> later)
{
    public static readonly TimeSpan Limit = TimeSpan.FromSeconds(120);

    private const string SaidNo = "L'utente ha detto di no. Non è stato fatto niente: non cercare un'altra strada.";
    private const string SaidNothing = "L'utente non ha risposto in tempo. Non è stato fatto niente.";

    private sealed record Open(string Id, string RequestId, string Sentence, Ask Ask, DateTimeOffset ExpiresAt, ITimer Timer, Action<UserAnswer> Answer);

    private readonly Dictionary<string, Open> _open = [];
    private int _count;

    /// <param name="requestId">How Claude calls it.</param>
    /// <param name="sentence">Id of the sound of the question.</param>
    /// <param name="ask">The question.</param>
    /// <param name="answer">Receives the answer, once.</param>
    public void Add(string requestId, string sentence, Ask ask, Action<UserAnswer> answer)
    {
        var id = $"p{++_count}";
        var timer = time.CreateTimer(_ => later(() => Resolve(id, "expired")), null, Limit, Timeout.InfiniteTimeSpan);
        var open = new Open(id, requestId, sentence, ask, time.GetUtcNow() + Limit, timer, answer);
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
        open.Answer(outcome == "allowed" ? new UserAnswer(true, open.Ask.Input, null) : new UserAnswer(false, null, outcome == "expired" ? SaidNothing : SaidNo));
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
