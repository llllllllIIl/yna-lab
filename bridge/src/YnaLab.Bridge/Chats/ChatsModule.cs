using Microsoft.Extensions.DependencyInjection.Extensions;

namespace YnaLab.Bridge.Chats;

/// <summary>Claude's chats on this PC: list, messages, pictures, replies (docs/api.md, "Claude's chats on the PC").</summary>
public static class ChatsModule
{
    public static void AddChats(this IServiceCollection services)
    {
        services.TryAddSingleton<IOwnSessions, OwnSessions>();
        services.TryAddSingleton<IProcesses, WindowsProcesses>();
        services.TryAddSingleton<IClaudeStarter, ClaudeStarter>();
        services.TryAddSingleton<IChatOpener, DesktopLink>();
        services.TryAddSingleton<ChatIndex>();
        services.TryAddSingleton<LiveSessions>();
        services.TryAddSingleton<ChatRuns>();
        services.TryAddSingleton<ReplyLog>();
        services.TryAddSingleton<ChatPictures>();
        services.TryAddSingleton<ChatCatalog>();
        services.TryAddSingleton<IChatCatalog>(sp => sp.GetRequiredService<ChatCatalog>());
        services.TryAddSingleton<Deliveries>();
        services.TryAddSingleton<ChatMonitor>();
        services.TryAddSingleton<NoteHelper>();
        services.TryAddSingleton<IChatReplies, ChatReplies>();
    }

    public static void MapChats(this WebApplication app) => ChatEndpoints.Map(app);
}
