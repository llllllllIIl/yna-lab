using Microsoft.Extensions.DependencyInjection.Extensions;

namespace YnaLab.Bridge.Chats;

/// <summary>Claude's chats on this PC: list, messages, pictures, replies (docs/api.md, "Claude's chats on the PC").</summary>
public static class ChatsModule
{
    public static void AddChats(this IServiceCollection services)
    {
        services.TryAddSingleton<IOwnSessions, OwnSessions>();
        services.TryAddSingleton<IChatCatalog, NoChats>();
        services.TryAddSingleton<IChatReplies, NoReplies>();
    }

    public static void MapChats(this WebApplication app)
    {
    }

    private sealed class OwnSessions : IOwnSessions
    {
        private readonly System.Collections.Concurrent.ConcurrentDictionary<string, byte> _ids = new(StringComparer.OrdinalIgnoreCase);
        public void Add(string sessionId) => _ids[sessionId] = 0;
        public bool Contains(string sessionId) => _ids.ContainsKey(sessionId);
    }

    private sealed class NoChats : IChatCatalog
    {
        public IReadOnlyList<ChatInfo> List(string? query, int limit, DateTimeOffset? before) => [];
        public ChatInfo? Find(string id) => null;
        public ChatPage? Messages(string id, int limit, string? before) => null;
        public IReadOnlyList<ChatHit> Search(string text, int limit) => [];
        public IReadOnlyList<ChatPage> Between(DateTimeOffset from, DateTimeOffset to, int messagesPerChat) => [];
        public Task<byte[]?> ImageAsync(string id, string image, int? width, CancellationToken ct) => Task.FromResult<byte[]?>(null);
    }

    private sealed class NoReplies : IChatReplies
    {
        public Task<ReplyTicket> SendAsync(string chatId, string text, string via, string clientId, CancellationToken ct) =>
            throw new ReplyRefusedException("Non disponibile.");
    }
}
