using Microsoft.Extensions.DependencyInjection.Extensions;
using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Voice;

namespace YnaLab.Bridge.Call;

/// <summary>/ws/call: one Claude that stays on the line for the whole call (docs/api.md, "Calls with Claude").</summary>
public static class CallModule
{
    /// <summary>MCP tools that Claude has only during a call.</summary>
    public static readonly Type[] Tools = [];

    public static void AddCalls(this IServiceCollection services)
    {
        services.TryAddSingleton<IClaudeLauncher, ClaudeLauncher>();
        services.AddSingleton(sp => new CallServices(
            sp.GetRequiredService<IChatCatalog>(),
            sp.GetRequiredService<ISpeaker>(),
            new ApprovalWriter(sp.GetRequiredService<BridgeOptions>().WorkspaceDir),
            sp.GetRequiredService<TimeProvider>()));
        services.AddSingleton<CallDesk>();
        services.AddHostedService(sp => sp.GetRequiredService<CallDesk>());
    }

    public static void MapCalls(this WebApplication app)
    {
        CallSocket.Map(app);
        // Before the web server stops: it would wait for the open connections.
        app.Lifetime.ApplicationStopping.Register(app.Services.GetRequiredService<CallDesk>().BeginStop);
    }
}
