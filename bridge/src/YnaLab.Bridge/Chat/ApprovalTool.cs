using System.ComponentModel;
using System.Text.Json;
using System.Text.Json.Nodes;
using ModelContextProtocol.Server;

namespace YnaLab.Bridge.Chat;

/// <summary>
/// MCP tool used by Claude Code as --permission-prompt-tool: each tool call that needs permission
/// is shown on the phone, and the phone's answer is returned in the format Claude Code expects.
/// </summary>
[McpServerToolType]
public static class ApprovalTool
{
    [McpServerTool(Name = "approve")]
    [Description("Chiede all'utente, sul telefono, il permesso di usare uno strumento.")]
    public static async Task<string> Approve(
        string tool_name,
        JsonElement input,
        string? tool_use_id,
        PermissionBroker broker,
        CancellationToken ct)
    {
        var allowed = await broker.RequestAsync(tool_name, ToolSummary.ForApproval(tool_name, input), ct);
        var result = allowed
            ? new JsonObject { ["behavior"] = "allow", ["updatedInput"] = JsonNode.Parse(input.GetRawText()) }
            : new JsonObject { ["behavior"] = "deny", ["message"] = "Negato dall'utente sul telefono" };
        return result.ToJsonString();
    }
}
