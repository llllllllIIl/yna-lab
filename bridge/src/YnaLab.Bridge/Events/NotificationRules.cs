using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Config;

namespace YnaLab.Bridge.Events;

/// <summary>
/// Decides when a chat deserves the user's attention: once for each finished turn, question or approval,
/// and never for something the user has already seen on the PC.
/// </summary>
internal sealed class NotificationRules(Notifications notifications, ChatIndex index, IUserPresence user, ConfigStore config, TimeProvider time)
{
    /// <summary>Claude can pause for a moment and go on: a turn is over when nothing moves for this long.</summary>
    private static readonly TimeSpan Settled = TimeSpan.FromSeconds(2.5);

    /// <summary>Most approvals are given by Claude's own rules in an instant.</summary>
    private static readonly TimeSpan ApprovalPatience = TimeSpan.FromSeconds(3);

    /// <summary>A chat closed while it was working; a restart of the Claude app takes less than this to continue.</summary>
    private static readonly TimeSpan GoneFor = TimeSpan.FromSeconds(10);

    private static readonly TimeSpan TooOld = TimeSpan.FromHours(24);
    private const int PicturesShown = 4;

    /// <summary>End: the finished turn it is about. Request: the open question or approval. No kind: only to be marked as seen.</summary>
    private sealed record Fact(string? Kind, string Text, DateTimeOffset At, string? End, string? Request, bool IsShort = false);

    /// <param name="chats">All the chats of the user, after every one of them was read.</param>
    /// <param name="unreadable">Chats that exist but could not be read now.</param>
    public void Check(IReadOnlyList<ChatSnapshot> chats, IReadOnlyCollection<string> unreadable)
    {
        if (notifications.IsFirstStart)
        {
            notifications.Start(chats.ToDictionary(c => c.Info.Id, c => new SeenMark(EndOf(c), RequestOf(c))));
            return;
        }
        foreach (var chat in chats)
        {
            notifications.Withdraw(chat.Info.Id, chat.LastPersonId, RequestOf(chat));
            if (FactOf(chat) is { } fact) Tell(chat, fact);
        }
        notifications.KeepOnly(chats.Select(c => c.Info.Id).Concat(unreadable).ToHashSet(StringComparer.OrdinalIgnoreCase));
    }

    /// <summary>The first line that fits wins.</summary>
    private Fact? FactOf(ChatSnapshot chat)
    {
        var seen = notifications.SeenOf(chat.Info.Id);
        var now = time.GetUtcNow();
        if (RequestOf(chat) is { } request)
        {
            if (request == seen.Request) return null;
            if (chat.Info.State == ChatState.Asks) return new Fact(NotificationKinds.Question, NotificationTexts.Question(chat.Info.Question), chat.Info.Since, null, request);
            return now - chat.Info.Since < ApprovalPatience ? null : new Fact(NotificationKinds.Approval, NotificationTexts.Approval, chat.Info.Since, null, request);
        }

        if (chat.Turn is not { } turn || EndOf(chat) is not { } end || end == seen.End) return null;
        if (chat.IsLive && (chat.Info.State != ChatState.Done || now - chat.Info.Since < Settled)) return null;
        if (turn.End is null)
        {
            // Open and idle without an answer: there was nothing to say. Closed in the middle of the work: it stopped.
            if (chat.IsLive) return new Fact(null, "", chat.Info.UpdatedAt, end, null);
            return now - chat.Info.UpdatedAt < GoneFor ? null : new Fact(NotificationKinds.Failed, NotificationTexts.Stopped, chat.Info.UpdatedAt, end, null);
        }
        if (now - turn.End.At < Settled) return null;

        var isShort = turn.End.At - turn.StartedAt < Transcript.LongTurn;
        return turn.End.Outcome switch
        {
            TurnOutcome.Interrupted => new Fact(null, "", turn.End.At, end, null),
            TurnOutcome.Failed => new Fact(NotificationKinds.Failed, Failures.Sentence(turn.End.Error), turn.End.At, end, null, isShort),
            _ when NotificationTexts.QuestionIn(turn.Closing) is { } question => new Fact(NotificationKinds.Question, question, turn.End.At, end, null),
            _ when turn.Shown.Count > 0 => new Fact(NotificationKinds.Images, NotificationTexts.Images(turn.Shown.Count), turn.End.At, end, null),
            _ => new Fact(NotificationKinds.Done, NotificationTexts.Done(chat.Info.LastClaude), turn.End.At, end, null, isShort),
        };
    }

    private void Tell(ChatSnapshot chat, Fact fact)
    {
        var info = chat.Info;
        var seen = notifications.SeenOf(info.Id);
        // After an answer in a few seconds the user is most likely still there.
        var isNews = fact.Kind is not null && !fact.IsShort && time.GetUtcNow() - fact.At <= TooOld
            && !(seen.End is null && fact.End is not null && index.IsInAnotherChat(fact.End, info.Id));
        // Before the mark: if the settings cannot be read now, the next look tries again.
        var isWanted = isNews && IsWanted(fact.Kind!, info.Id);
        notifications.See(info.Id, new SeenMark(fact.End ?? seen.End, fact.Request ?? seen.Request));
        if (!isNews) return;

        var isThere = user.IsLookingAtClaude();
        if (!isThere) notifications.MarkUnread(info.Id, chat.LastPersonId);
        if (!isWanted) return;
        notifications.Add(
            new Notification($"{info.Id}:{fact.End ?? fact.Request}:{fact.Kind}", fact.Kind!, new NotificationChat(info.Id, info.Title), fact.Text, fact.At,
                fact.Request is null ? [.. chat.Turn!.Shown.Take(PicturesShown)] : [], isThere),
            chat.LastPersonId, fact.Request);
    }

    private bool IsWanted(string kind, string chatId)
    {
        var settings = config.Load().Notifications ?? new NotificationSettings();
        return !settings.Muted.Contains(chatId, StringComparer.OrdinalIgnoreCase) && kind switch
        {
            NotificationKinds.Images => settings.Images,
            NotificationKinds.Question => settings.Question,
            NotificationKinds.Approval => settings.Approval,
            NotificationKinds.Failed => settings.Failed,
            _ => settings.Done,
        };
    }

    /// <summary>The question or the approval that is waiting now.</summary>
    private static string? RequestOf(ChatSnapshot chat) => chat.Info.State switch
    {
        ChatState.Asks when chat.Info.Question is { } question => question.Id,
        ChatState.Asks or ChatState.NeedsApproval => $"{chat.Info.Since.ToUnixTimeMilliseconds()}",
        _ => null,
    };

    private static string? EndOf(ChatSnapshot chat) => chat.Turn is { } turn ? turn.End?.Id ?? $"open-{turn.Offset}" : null;
}
