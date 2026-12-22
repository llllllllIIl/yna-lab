using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Events;

public sealed record NotificationChat(string Id, string Title);

/// <summary>Kind: images, question, approval, done or failed.</summary>
public sealed record Notification(
    string Id, string Kind, NotificationChat Chat, string Text, DateTimeOffset At, IReadOnlyList<ChatImage> Images, bool Read);

internal static class NotificationKinds
{
    public const string Images = "images", Question = "question", Approval = "approval", Done = "done", Failed = "failed";
}
