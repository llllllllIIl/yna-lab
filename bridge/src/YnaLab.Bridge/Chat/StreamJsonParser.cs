using System.Text.Json;

namespace YnaLab.Bridge.Chat;

/// <summary>Reads one line of `claude -p --output-format stream-json` and returns what the phone should see.</summary>
public static class StreamJsonParser
{
    public static IEnumerable<ChatEvent> ParseLine(string line)
    {
        if (string.IsNullOrWhiteSpace(line)) return [];
        try
        {
            using var doc = JsonDocument.Parse(line);
            return Parse(doc.RootElement).ToList();
        }
        catch (JsonException)
        {
            return [];
        }
    }

    private static IEnumerable<ChatEvent> Parse(JsonElement root)
    {
        if (root.ValueKind != JsonValueKind.Object) yield break;
        switch (Str(root, "type"))
        {
            case "system" when Str(root, "subtype") == "init" && Str(root, "session_id") is { } id:
                yield return new SessionStarted(id);
                break;

            case "assistant":
                if (!root.TryGetProperty("message", out var msg) || !msg.TryGetProperty("content", out var content)
                    || content.ValueKind != JsonValueKind.Array) yield break;
                foreach (var block in content.EnumerateArray())
                {
                    switch (Str(block, "type"))
                    {
                        case "text" when Str(block, "text") is { Length: > 0 } text:
                            yield return new AssistantText(text);
                            break;
                        case "tool_use" when Str(block, "name") is { } name:
                            yield return new ToolUse(name,
                                ToolSummary.Of(name, block.TryGetProperty("input", out var input) ? input : default));
                            break;
                    }
                }
                break;

            case "result":
                yield return new Finished(Str(root, "session_id") ?? "",
                    root.TryGetProperty("is_error", out var err) && err.ValueKind == JsonValueKind.True);
                break;
        }
    }

    internal static string? Str(JsonElement e, string name) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String
            ? v.GetString()
            : null;
}

public static class ToolSummary
{
    /// <summary>The command for Bash, the file for file tools, otherwise the tool's name.</summary>
    public static string Of(string toolName, JsonElement input)
    {
        string Num(string name, string fallback = "0") =>
            input.ValueKind == JsonValueKind.Object && input.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number
                ? v.GetRawText() : fallback;
        string Button() => StreamJsonParser.Str(input, "button")?.ToLowerInvariant() switch
        {
            "right" => "destro",
            "middle" => "centrale",
            _ => "sinistro",
        };
        switch (toolName)
        {
            case "mcp__ynalab__click":
                return $"Clic {Button()} a {Num("x")},{Num("y")} sullo schermo {Num("screen")}";
            case "mcp__ynalab__scroll":
                return $"Scorrere di {Num("amount")} a {Num("x")},{Num("y")} sullo schermo {Num("screen")}";
            case "mcp__ynalab__key":
                return $"Premere {StreamJsonParser.Str(input, "combo") ?? "?"}";
            case "mcp__ynalab__type_text":
                var text = (StreamJsonParser.Str(input, "text") ?? "").ReplaceLineEndings(" ");
                return $"Scrivere: «{(text.Length > 60 ? text[..60] + "…" : text)}»";
        }

        var detail = toolName switch
        {
            "Bash" or "PowerShell" => StreamJsonParser.Str(input, "command"),
            "Read" or "Write" or "Edit" or "NotebookEdit" => StreamJsonParser.Str(input, "file_path") ?? StreamJsonParser.Str(input, "notebook_path"),
            _ => null,
        };
        return string.IsNullOrWhiteSpace(detail) ? toolName : detail;
    }
}
