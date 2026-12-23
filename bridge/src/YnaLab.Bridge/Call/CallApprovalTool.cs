using System.ComponentModel;
using System.Text.Json;
using System.Text.Json.Nodes;
using ModelContextProtocol.Server;

namespace YnaLab.Bridge.Call;

/// <summary>The same questions of a call, for a Claude Code that asks with a tool instead of its own lines (see <see cref="ClaudeLauncher"/>).</summary>
[McpServerToolType]
internal sealed class CallApprovalTool(CurrentCall current)
{
    public const string Name = "call_approve";

    [McpServerTool(Name = Name), Description("Non usarlo: serve al programma per chiedere un permesso all'utente.")]
    public async Task<string> Approve(string tool_name, JsonElement input, string? tool_use_id = null, CancellationToken ct = default)
    {
        var answer = current.Find() is { } call ? await call.AskUserAsync(tool_name, input, ct) : UserAnswer.None;
        var result = answer.Allow
            ? new JsonObject { ["behavior"] = "allow", ["updatedInput"] = answer.Input?.DeepClone() }
            : new JsonObject { ["behavior"] = "deny", ["message"] = answer.Message ?? "No." };
        return result.ToJsonString();
    }
}
