using System.Text.Json;
using System.Text.Json.Nodes;

namespace YnaLab.Bridge.Call;

/// <summary>A line written by claude in stream-json, reduced to what a call needs.</summary>
internal abstract record ClaudeLine
{
    public const string InitializeId = "init";

    /// <summary>Null when the line means nothing for a call or cannot be read.</summary>
    public static ClaudeLine? Parse(string line)
    {
        if (line.Length == 0 || line[0] != '{') return null;
        try
        {
            using var document = JsonDocument.Parse(line);
            var root = document.RootElement;
            if (Json.Text(root, "parent_tool_use_id") is not null) return null; // written by a helper of Claude, not to the user
            return Json.Text(root, "type") switch
            {
                "stream_event" => Json.Get(root, "event") is { } e ? OfStream(e) : null,
                "assistant" => new ClaudeBlock(ToolIds(root, "tool_use", "id"), Json.Text(root, "error"), Json.Text(root, "api_error"), Json.Get(root, "message") is { } m && Json.Text(m, "model") == "<synthetic>"),
                "user" => new ToolsDone(ToolIds(root, "tool_result", "tool_use_id")),
                "result" => new TurnResult(Json.IsTrue(root, "is_error"), Json.Text(root, "api_error"), Json.Int(root, "api_error_status"), Json.Text(root, "result")),
                "control_request" => OfRequest(root),
                "control_cancel_request" when Json.Text(root, "request_id") is { } id => new ToolWithdrawn(id),
                "control_response" => Json.Get(root, "response") is { } r ? OfResponse(r) : null,
                "system" => OfSystem(root),
                "rate_limit_event" => Json.Get(root, "rate_limit_info") is { } info && Json.Text(info, "status") == "rejected" ? new LimitReached(Resets(info)) : null,
                _ => null,
            };
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static ClaudeLine? OfStream(JsonElement e) => Json.Text(e, "type") switch
    {
        "content_block_start" when Json.Get(e, "content_block") is { } block && Json.Text(block, "type") == "tool_use" => new ToolBegins(Json.Text(block, "name") ?? ""),
        "content_block_delta" when Json.Get(e, "delta") is { } delta && Json.Text(delta, "type") == "text_delta" => new TextDelta(Json.Text(delta, "text") ?? ""),
        "content_block_stop" => new BlockEnds(),
        _ => null,
    };

    private static ClaudeLine? OfRequest(JsonElement root) =>
        Json.Text(root, "request_id") is { } id && Json.Get(root, "request") is { } request && Json.Text(request, "subtype") == "can_use_tool"
            ? new ToolWanted(id, Json.Text(request, "tool_name") ?? "", Json.Get(request, "input")?.Clone() ?? default)
            : null;

    private static ClaudeLine? OfResponse(JsonElement response) => Json.Text(response, "request_id") switch
    {
        null => null,
        InitializeId => Json.Text(response, "subtype") == "success" ? new Initialized() : null,
        var id => new Interrupted(id, Json.Get(response, "response") is { } r
            ? Json.List(r, "cancelled").Where(c => c.ValueKind == JsonValueKind.String).Select(c => c.GetString()!).ToList()
            : []),
    };

    private static ClaudeLine? OfSystem(JsonElement root) => Json.Text(root, "subtype") switch
    {
        "init" => new TurnBegins(Json.Text(root, "session_id"), Json.Text(root, "claude_code_version")),
        "api_retry" => new Retrying(Json.Int(root, "attempt") ?? 1),
        _ => null,
    };

    private static List<string> ToolIds(JsonElement root, string type, string idName) =>
        Json.Get(root, "message") is { } message
            ? Json.List(message, "content").Where(b => Json.Text(b, "type") == type).Select(b => Json.Text(b, idName)).OfType<string>().ToList()
            : [];

    private static DateTimeOffset? Resets(JsonElement info) =>
        Json.Get(info, "resetsAt") is { ValueKind: JsonValueKind.Number } at && at.TryGetInt64(out var seconds) && seconds is > 0 and < 32_503_680_000
            ? DateTimeOffset.FromUnixTimeSeconds(seconds)
            : null;

    // What the bridge writes.

    public static string Initialize() => Request(InitializeId, new JsonObject { ["subtype"] = "initialize", ["hooks"] = null });

    public static string Interrupt(string id) => Request(id, new JsonObject { ["subtype"] = "interrupt", ["cancel_queued"] = true });

    /// <summary>client_composed: "/" and "@" in the text are plain characters.</summary>
    public static string User(string uuid, string text) => new JsonObject
    {
        ["type"] = "user",
        ["message"] = new JsonObject { ["role"] = "user", ["content"] = text },
        ["parent_tool_use_id"] = null,
        ["uuid"] = uuid,
        ["origin"] = new JsonObject { ["kind"] = "human" },
        ["client_composed"] = true,
    }.ToJsonString();

    public static string Allow(string id, JsonObject input) => Response(id, new JsonObject { ["behavior"] = "allow", ["updatedInput"] = input.DeepClone() });

    public static string Deny(string id, string message) => Response(id, new JsonObject { ["behavior"] = "deny", ["message"] = message });

    private static string Request(string id, JsonObject request) =>
        new JsonObject { ["type"] = "control_request", ["request_id"] = id, ["request"] = request }.ToJsonString();

    private static string Response(string id, JsonObject response) => new JsonObject
    {
        ["type"] = "control_response",
        ["response"] = new JsonObject { ["subtype"] = "success", ["request_id"] = id, ["response"] = response },
    }.ToJsonString();
}

internal sealed record Initialized : ClaudeLine;
internal sealed record TurnBegins(string? SessionId, string? Version) : ClaudeLine;
internal sealed record TextDelta(string Text) : ClaudeLine;
internal sealed record BlockEnds : ClaudeLine;
internal sealed record ToolBegins(string Tool) : ClaudeLine;
/// <param name="Synthetic">Written by Claude Code itself, in English: "Prompt is too long".</param>
internal sealed record ClaudeBlock(IReadOnlyList<string> Tools, string? Error, string? ApiError, bool Synthetic) : ClaudeLine;
internal sealed record ToolsDone(IReadOnlyList<string> Tools) : ClaudeLine;
internal sealed record ToolWanted(string RequestId, string Tool, JsonElement Input) : ClaudeLine;
internal sealed record ToolWithdrawn(string RequestId) : ClaudeLine;
internal sealed record Interrupted(string RequestId, IReadOnlyList<string> Cancelled) : ClaudeLine;
internal sealed record TurnResult(bool IsError, string? ApiError, int? Status, string? Text) : ClaudeLine;
internal sealed record Retrying(int Attempt) : ClaudeLine;
internal sealed record LimitReached(DateTimeOffset? ResetsAt) : ClaudeLine;
