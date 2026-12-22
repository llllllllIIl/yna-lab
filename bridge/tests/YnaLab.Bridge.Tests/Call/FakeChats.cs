using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Tests.Call;

/// <summary>Chats of the PC written by hand.</summary>
public sealed class FakeChats : IChatCatalog, IChatReplies
{
    public static readonly DateTimeOffset Now = new(2026, 12, 22, 9, 41, 0, TimeSpan.Zero);

    private readonly List<ChatInfo> _chats = [];
    private readonly Dictionary<string, List<ChatMessage>> _messages = [];
    public readonly List<(string Chat, string Text, string Via)> Sent = [];
    public string? Refusal { get; set; }

    /// <summary>The files of the chats cannot be read.</summary>
    public bool Broken { get; set; }

    private void Check()
    {
        if (Broken) throw new IOException("the files are locked");
    }

    public (DateTimeOffset From, DateTimeOffset To)? AskedBetween { get; private set; }

    public ChatInfo Add(string id, string title, ChatState state = ChatState.Done, string[]? reply = null, int images = 0, params ChatMessage[] messages)
    {
        var chat = new ChatInfo(id, title, title.ToLowerInvariant(), state, state == ChatState.Working ? "Scrive il codice" : null, Now.AddMinutes(-2), Now.AddMinutes(-2),
            messages.LastOrDefault(m => m.Role == "user")?.Text, messages.LastOrDefault(m => m.Role == "claude")?.Text, images, [], images > 0, reply ?? ["note"], null);
        lock (_chats) _chats.Add(chat);
        _messages[id] = [.. messages];
        return chat;
    }

    public static ChatMessage Message(string role, string text, params ChatImage[] images) =>
        new(Guid.NewGuid().ToString(), role, text, Now.AddMinutes(-3), null, images);

    public IReadOnlyList<ChatInfo> List(string? query = null, int limit = 40, DateTimeOffset? before = null)
    {
        Check();
        lock (_chats) return _chats.Where(c => query is null || c.Title.Contains(query, StringComparison.OrdinalIgnoreCase)).Take(limit).ToList();
    }

    public ChatInfo? Find(string id)
    {
        Check();
        lock (_chats) return _chats.FirstOrDefault(c => c.Id == id);
    }

    public ChatPage? Messages(string id, int limit = 40, string? before = null) =>
        Find(id) is { } chat ? new ChatPage(chat, _messages[id].TakeLast(limit).ToList(), _messages[id].Count > limit) : null;

    public IReadOnlyList<ChatHit> Search(string text, int limit = 8) =>
        List().SelectMany(c => _messages[c.Id].Where(m => m.Text.Contains(text, StringComparison.OrdinalIgnoreCase))
            .Select(m => new ChatHit(c.Id, c.Title, m.Role, m.At, m.Text))).Take(limit).ToList();

    public IReadOnlyList<ChatPage> Between(DateTimeOffset from, DateTimeOffset to, int messagesPerChat = 6)
    {
        AskedBetween = (from, to);
        return List().Where(c => _messages[c.Id].Count > 0).Select(c => Messages(c.Id, messagesPerChat)!).ToList();
    }

    public Task<byte[]?> ImageAsync(string id, string image, int? width, CancellationToken ct) =>
        Task.FromResult(_messages.GetValueOrDefault(id)?.Any(m => m.Images.Any(i => i.Id == image)) == true ? new byte[] { 0xFF, 0xD8, 0xFF, 0xD9 } : null);

    public Task<ReplyTicket> SendAsync(string chatId, string text, string via, string clientId, CancellationToken ct)
    {
        if (Refusal is not null) throw new ReplyRefusedException(Refusal);
        lock (Sent) Sent.Add((chatId, text, via));
        return Task.FromResult(new ReplyTicket("d1", Find(chatId)!.Reply[0]));
    }
}
