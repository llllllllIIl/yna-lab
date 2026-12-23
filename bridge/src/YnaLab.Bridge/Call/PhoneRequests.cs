using System.Text.Json;
using System.Text.Json.Nodes;

namespace YnaLab.Bridge.Call;

/// <param name="Ok">Done.</param>
/// <param name="Result">What the phone gave back.</param>
/// <param name="Error">not_authorized, not_found, invalid, failed, or <see cref="NoAnswer"/>.</param>
internal sealed record PhoneAnswer(bool Ok, JsonElement Result, string? Error)
{
    /// <summary>The phone said nothing: the thing may have been done or not.</summary>
    public const string NoAnswer = "no_answer";

    public static readonly PhoneAnswer None = new(false, default, NoAnswer);
}

/// <summary>What the phone was asked to do and did not answer yet. Used by one thread at a time.</summary>
internal sealed class PhoneRequests(MessageLog messages, TimeProvider time, Action<Action> later)
{
    public static readonly TimeSpan Limit = TimeSpan.FromSeconds(10);

    private readonly Dictionary<string, (TaskCompletionSource<PhoneAnswer> Answer, ITimer Timer)> _open = [];
    private int _count;

    /// <summary>Returns the id of the request.</summary>
    public string Send(string op, JsonObject args, TaskCompletionSource<PhoneAnswer> answer)
    {
        var id = $"r{++_count}";
        _open[id] = (answer, time.CreateTimer(_ => later(() => Settle(id, PhoneAnswer.None)), null, Limit, Timeout.InfiniteTimeSpan));
        messages.Add(new { type = "phone_request", id, op, args, expiresAt = time.GetUtcNow() + Limit }, key: id);
        return id;
    }

    public void Settle(string id, PhoneAnswer answer)
    {
        if (!_open.Remove(id, out var request)) return;
        request.Timer.Dispose();
        messages.Remove(id); // a phone that comes back must not do it any more
        request.Answer.TrySetResult(answer);
    }

    public void GiveUp()
    {
        foreach (var id in _open.Keys.ToList()) Settle(id, PhoneAnswer.None);
    }
}
