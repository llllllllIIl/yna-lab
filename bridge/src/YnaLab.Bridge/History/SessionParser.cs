using System.Text;
using System.Text.Json;

namespace YnaLab.Bridge.History;

public sealed record ChatLine(string Role, string Text, DateTimeOffset Timestamp);

public sealed record SessionSummary(string Id, string Cwd, string Title, DateTimeOffset UpdatedAt, int MessageCount);

public sealed record SessionDetail(SessionSummary Summary, IReadOnlyList<ChatLine> Messages);

/// <summary>
/// Turns a Claude Code session file (one JSON object per line) into the conversation a person would read:
/// user prompts and assistant text only. Tool calls, tool results, thinking, meta lines, sub-agent lines,
/// slash-command wrappers and broken lines are skipped.
/// </summary>
public static class SessionParser
{
    private const int TitleMax = 80;

    public static SessionDetail? Parse(string sessionId, IEnumerable<string> jsonlLines)
    {
        var messages = new List<ChatLine>();
        string? cwd = null;
        string? customTitle = null;
        DateTimeOffset lastTimestamp = default;

        foreach (var line in jsonlLines)
        {
            if (string.IsNullOrWhiteSpace(line)) continue;
            JsonDocument doc;
            try { doc = JsonDocument.Parse(line); }
            catch (JsonException) { continue; }

            using (doc)
            {
                var root = doc.RootElement;
                if (root.ValueKind != JsonValueKind.Object) continue;
                var type = Str(root, "type");

                if (type == "custom-title" && Str(root, "customTitle") is { Length: > 0 } t) customTitle = t;
                if (type is not ("user" or "assistant")) continue;
                if (Bool(root, "isMeta") || Bool(root, "isSidechain")) continue;

                cwd ??= Str(root, "cwd");
                var ts = root.TryGetProperty("timestamp", out var tsEl) && tsEl.ValueKind == JsonValueKind.String
                         && tsEl.TryGetDateTimeOffset(out var parsed)
                    ? parsed
                    : lastTimestamp;

                var text = ExtractText(root);
                if (string.IsNullOrWhiteSpace(text)) continue;
                if (type == "user" && text.TrimStart().StartsWith('<')) continue;

                messages.Add(new ChatLine(type, text.Trim(), ts));
                if (ts > lastTimestamp) lastTimestamp = ts;
            }
        }

        if (messages.Count == 0) return null;

        var title = customTitle ?? messages.FirstOrDefault(m => m.Role == "user")?.Text ?? messages[0].Text;
        title = title.ReplaceLineEndings(" ");
        if (title.Length > TitleMax) title = title[..TitleMax] + "…";

        return new SessionDetail(
            new SessionSummary(sessionId, cwd ?? "", title, lastTimestamp, messages.Count),
            messages);
    }

    private static string? ExtractText(JsonElement root)
    {
        if (!root.TryGetProperty("message", out var message) || message.ValueKind != JsonValueKind.Object) return null;
        if (!message.TryGetProperty("content", out var content)) return null;
        if (content.ValueKind == JsonValueKind.String) return content.GetString();
        if (content.ValueKind != JsonValueKind.Array) return null;

        var sb = new StringBuilder();
        foreach (var block in content.EnumerateArray())
        {
            if (block.ValueKind == JsonValueKind.Object && Str(block, "type") == "text" && Str(block, "text") is { } t)
            {
                if (sb.Length > 0) sb.Append("\n\n");
                sb.Append(t);
            }
        }
        return sb.ToString();
    }

    private static string? Str(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static bool Bool(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.True;
}
