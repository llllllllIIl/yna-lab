using YnaLab.Bridge.Call;

namespace YnaLab.Bridge.Chat;

/// <summary>
/// The lines of one run of the old chat, as the phone should get them. What Claude Code writes by itself (errors, in
/// English) is not an answer: if nothing else comes, it becomes one sentence for the user.
/// </summary>
internal sealed class RunOutput(TimeProvider time)
{
    private readonly List<string?> _marks = [];
    private DateTimeOffset? _limitEnds;
    private bool _notClaude, _spoke;

    public IEnumerable<ChatEvent> Read(string line)
    {
        var read = ClaudeLine.Parse(line);
        if (read is LimitReached limit) _limitEnds = limit.ResetsAt;
        if (read is ClaudeBlock block && (block.Synthetic || block.Error is not null))
        {
            _notClaude = true;
            _marks.AddRange([block.Error, block.ApiError]);
            yield break;
        }
        foreach (var e in StreamJsonParser.ParseLine(line))
        {
            _spoke |= e is AssistantText;
            if (e is Finished end && read is TurnResult result && (end.IsError || _notClaude && !_spoke))
            {
                yield return new AssistantText(ClaudeFailure.From(_marks.Append(result.ApiError), result.Status, _limitEnds).Sentence(time.GetLocalNow()));
                yield return end with { IsError = true };
            }
            else yield return e;
        }
    }
}
