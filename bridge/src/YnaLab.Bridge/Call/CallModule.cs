using System.Reflection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using ModelContextProtocol.Server;
using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Voice;

namespace YnaLab.Bridge.Call;

/// <summary>/ws/call: one Claude that stays on the line for the whole call (docs/api.md, "Calls with Claude").</summary>
public static class CallModule
{
    /// <summary>MCP tools that Claude has only during a call.</summary>
    public static readonly Type[] Tools = [typeof(ChatTools), typeof(PhoneTools), typeof(PcTools), typeof(CallApprovalTool)];

    private static readonly HashSet<string> ToolNames = [.. Tools.SelectMany(t => t.GetMethods()).Select(m => m.GetCustomAttribute<McpServerToolAttribute>()?.Name).OfType<string>()];

    public static void AddCalls(this IServiceCollection services)
    {
        services.TryAddSingleton<IClaudeLauncher, ClaudeLauncher>();
        services.AddSingleton(sp => new CallServices(
            sp.GetRequiredService<IChatCatalog>(),
            sp.GetRequiredService<ISpeaker>(),
            new ApprovalWriter(sp.GetRequiredService<BridgeOptions>().WorkspaceDir),
            sp.GetRequiredService<TimeProvider>()));
        services.TryAddSingleton<IOpenWindows, WindowsOpenWindows>();
        services.AddHttpContextAccessor();
        services.AddSingleton<CurrentCall>();
        services.AddSingleton<CallDesk>();
        services.AddHostedService(sp => sp.GetRequiredService<CallDesk>());
    }

    /// <summary>The Claude of the old chat does not even see the tools of a call.</summary>
    public static Task ChooseTools(HttpContext http, McpServerOptions options, CancellationToken ct)
    {
        if (CurrentCall.KeyOf(http) is not null || options.ToolCollection is not { } all) return Task.CompletedTask;
        var others = new McpServerPrimitiveCollection<McpServerTool>();
        foreach (var tool in all.Where(t => !ToolNames.Contains(t.ProtocolTool.Name))) others.Add(tool);
        options.ToolCollection = others;
        return Task.CompletedTask;
    }

    public static void MapCalls(this WebApplication app)
    {
        CallSocket.Map(app);
        // Before the web server stops: it would wait for the open connections.
        app.Lifetime.ApplicationStopping.Register(app.Services.GetRequiredService<CallDesk>().BeginStop);
    }
}
