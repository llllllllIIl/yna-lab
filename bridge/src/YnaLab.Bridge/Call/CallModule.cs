namespace YnaLab.Bridge.Call;

/// <summary>/ws/call: one Claude that stays on the line for the whole call (docs/api.md, "Calls with Claude").</summary>
public static class CallModule
{
    /// <summary>MCP tools that Claude has only during a call.</summary>
    public static readonly Type[] Tools = [];

    public static void AddCalls(this IServiceCollection services)
    {
    }

    public static void MapCalls(this WebApplication app)
    {
    }
}
