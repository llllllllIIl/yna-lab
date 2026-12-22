using System.Text.Json.Nodes;
using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Call;

/// <summary>How Claude Code is started for a call: nothing of the user's own setup, so that it is ready in a second.</summary>
internal static class ClaudeCommand
{
    /// <summary>The secrets travel in the environment: other programs can read a command line.</summary>
    private const string SecretVariable = "YNALAB_MCP", KeyVariable = "YNALAB_CALL";

    public static IReadOnlyList<string> Arguments(ClaudeStart start, int port, bool askWithTool = false) =>
    [
        "-p",
        "--input-format", "stream-json",
        "--output-format", "stream-json",
        "--verbose",
        "--include-partial-messages",
        "--model", start.Model == "fast" ? "sonnet" : "opus",
        "--fallback-model", start.Model == "fast" ? "haiku" : "sonnet",
        "--effort", "low",
        "--system-prompt", CallPrompt.Text,
        "--permission-mode", "default",
        "--permission-prompt-tool", askWithTool ? ApprovalWriter.ToolPrefix + CallApprovalTool.Name : "stdio",
        "--setting-sources", "",
        "--strict-mcp-config",
        "--mcp-config", McpConfig(port),
        "--settings", new JsonObject { ["permissions"] = new JsonObject { ["deny"] = new JsonArray([.. CallTools.Forbidden.Select(f => JsonValue.Create(f))]) } }.ToJsonString(),
        "--disable-slash-commands",
        "--tools", CallTools.OfClaude,
        "--allowedTools", CallTools.Free,
        start.Resume ? "--resume" : "--session-id", start.SessionId,
        "--name", "YNA Lab",
    ];

    private static string McpConfig(int port) => new JsonObject
    {
        ["mcpServers"] = new JsonObject
        {
            [CallTools.Server] = new JsonObject
            {
                ["type"] = "http",
                ["url"] = $"http://127.0.0.1:{port}/mcp",
                ["headers"] = new JsonObject { [McpSecret.Header] = $"${{{SecretVariable}}}", [CurrentCall.Header] = $"${{{KeyVariable}}}" },
                ["alwaysLoad"] = true,
                ["timeout"] = 180_000,
            },
        },
    }.ToJsonString();

    /// <summary>Removes what a Claude session around the bridge would pass on, and adds what a call needs.</summary>
    public static void Prepare(IDictionary<string, string?> environment, McpSecret secret, ClaudeStart start)
    {
        foreach (var name in environment.Keys.Where(k => k.StartsWith("CLAUDE", StringComparison.OrdinalIgnoreCase) || k.StartsWith("ANTHROPIC", StringComparison.OrdinalIgnoreCase)).ToList())
            environment.Remove(name);
        environment["CLAUDE_CODE_DISABLE_AUTO_MEMORY"] = "1";
        environment["CLAUDE_CODE_DISABLE_BACKGROUND_TASKS"] = "1";
        environment["CLAUDE_CODE_USE_POWERSHELL_TOOL"] = "1";
        environment["CLAUDE_CODE_MAX_RETRIES"] = "5"; // about 9 seconds: longer is worse than an honest "it does not answer"
        environment[SecretVariable] = secret.Value;
        environment[KeyVariable] = start.Key;
    }
}
