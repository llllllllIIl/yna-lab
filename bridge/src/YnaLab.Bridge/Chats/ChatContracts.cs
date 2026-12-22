using System.Text.Json.Serialization;

namespace YnaLab.Bridge.Chats;

[JsonConverter(typeof(ChatStateConverter))]
public enum ChatState { Working, NeedsApproval, Asks, Done, Closed }

public sealed class ChatStateConverter() : JsonStringEnumConverter<ChatState>(System.Text.Json.JsonNamingPolicy.SnakeCaseLower);

public sealed record ChatImage(string Id, int Width, int Height, string? Caption);

public sealed record ChatWork(int Seconds, int Tools);

/// <summary>Role: user, claude or note (a message from another chat).</summary>
public sealed record ChatMessage(string Id, string Role, string Text, DateTimeOffset At, ChatWork? Work, IReadOnlyList<ChatImage> Images);

public sealed record ChatPage(ChatInfo Chat, IReadOnlyList<ChatMessage> Messages, bool More);

public sealed record ChatOption(string Label, string? Detail);

public sealed record ChatQuestionItem(string? Header, string Text, bool Multi, IReadOnlyList<ChatOption> Options);

public sealed record ChatQuestion(string Id, IReadOnlyList<ChatQuestionItem> Items);

public sealed record ChatInfo(
    string Id,
    string Title,
    string Project,
    ChatState State,
    string? Activity,
    DateTimeOffset Since,
    DateTimeOffset UpdatedAt,
    string? LastUser,
    string? LastClaude,
    int Images,
    IReadOnlyList<string> Thumbnails,
    bool Unread,
    IReadOnlyList<string> Reply,
    ChatQuestion? Question);

/// <summary>One passage found by a search.</summary>
public sealed record ChatHit(string ChatId, string Title, string Role, DateTimeOffset At, string Passage);

/// <summary>Everything the bridge knows about Claude's chats on this PC. Answers come from memory, in milliseconds.</summary>
public interface IChatCatalog
{
    /// <summary>Open chats first, then the most recent. The calls made by YNA Lab are never included.</summary>
    IReadOnlyList<ChatInfo> List(string? query = null, int limit = 40, DateTimeOffset? before = null);

    ChatInfo? Find(string id);

    /// <summary>The newest messages before <paramref name="before"/>, oldest first. Null if the chat does not exist.</summary>
    ChatPage? Messages(string id, int limit = 40, string? before = null);

    IReadOnlyList<ChatHit> Search(string text, int limit = 8);

    /// <summary>What was said in all the chats between two moments, by chat, oldest first.</summary>
    IReadOnlyList<ChatPage> Between(DateTimeOffset from, DateTimeOffset to, int messagesPerChat = 6);

    /// <summary>A picture as JPEG, at most <paramref name="width"/> pixels wide. Null if it does not exist any more.</summary>
    Task<byte[]?> ImageAsync(string id, string image, int? width, CancellationToken ct);
}

/// <summary>Why a reply could not be sent, in words for the user.</summary>
public class ReplyRefusedException(string message) : Exception(message);

public sealed class ChatNotFoundException() : ReplyRefusedException("Questa chat non c'è più.");

public sealed record ReplyTicket(string DeliveryId, string Via);

public interface IChatReplies
{
    /// <summary>via: auto, resume, note or copy. The outcome follows as "delivery" events.</summary>
    Task<ReplyTicket> SendAsync(string chatId, string text, string via, string clientId, CancellationToken ct);
}

/// <summary>Sessions started by YNA Lab itself: calls, replies, helpers. They are not the user's chats and never notify.</summary>
public interface IOwnSessions
{
    void Add(string sessionId);
    bool Contains(string sessionId);
}
