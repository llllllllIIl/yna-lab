using System.Collections.Frozen;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace YnaLab.Bridge.Chats;

/// <summary>
/// Reads one line of a session file. The format belongs to Claude Code and changes without notice,
/// so nothing here fails on a surprise: what is not understood is reported as unknown and left out.
/// </summary>
internal static partial class SessionLine
{
    private const string InterruptedMark = "[Request interrupted by user", ProgramItself = "<synthetic>";

    private static readonly FrozenSet<string> NotNeeded = new[]
    {
        "api-request", "api-request-blob", "api-request-route", "api-request-shape", "artifact-autoreact-ledger", "atis-latch",
        "bridge-session", "call-started", "cost-state", "data-flow-incomplete", "data-flow-records", "denial-counts", "derived-from",
        "file-history-delta", "file-history-snapshot", "last-prompt", "mode", "session-owner", "summary", "system",
        "tools-used",
    }.ToFrozenSet();

    public static SessionRecord Parse(ReadOnlySpan<byte> line, long offset)
    {
        var record = new SessionRecord { Offset = offset, Length = line.Length, Id = $"00000000-0000-0000-0000-{offset:x12}" };
        try
        {
            if (LeadingType(line) is { } type && NotNeeded.Contains(type)) return record;
            Read(line, record);
        }
        catch (JsonException)
        {
            record.Kind = RecordKind.Unreadable;
        }
        return record;
    }

    /// <summary>Most bookkeeping lines begin with their type: they can be dropped without reading the rest.</summary>
    private static string? LeadingType(ReadOnlySpan<byte> line)
    {
        var start = "{\"type\":\""u8;
        if (!line.StartsWith(start)) return null;
        var rest = line[start.Length..];
        var end = rest.IndexOf((byte)'"');
        return end is < 1 or > 60 ? null : Encoding.UTF8.GetString(rest[..end]);
    }

    private static void Read(ReadOnlySpan<byte> line, SessionRecord record)
    {
        string? type = null, operation = null, title = null, turnOrigin = null;
        ReadOnlySpan<byte> message = default, attachment = default, origin = default, content = default;
        int messageStart = 0, attachmentStart = 0;
        bool side = false, meta = false, hidden = false, apiError = false;

        var root = new JsonProperties(line);
        while (root.Next())
        {
            var name = root.Name;
            var value = root.Value;
            if (name.SequenceEqual("type"u8)) type = Json.Text(value);
            else if (name.SequenceEqual("uuid"u8)) record.Id = Json.Text(value) ?? record.Id;
            else if (name.SequenceEqual("timestamp"u8)) record.At = Json.Time(value);
            else if (name.SequenceEqual("message"u8)) { message = value; messageStart = root.ValueStart; }
            else if (name.SequenceEqual("attachment"u8)) { attachment = value; attachmentStart = root.ValueStart; }
            else if (name.SequenceEqual("origin"u8)) origin = value;
            else if (name.SequenceEqual("isSidechain"u8)) side = Json.IsTrue(value);
            else if (name.SequenceEqual("isMeta"u8)) meta = Json.IsTrue(value);
            else if (name.SequenceEqual("isCompactSummary"u8) || name.SequenceEqual("isVisibleInTranscriptOnly"u8)) hidden |= Json.IsTrue(value);
            else if (name.SequenceEqual("isApiErrorMessage"u8)) apiError = Json.IsTrue(value);
            else if (name.SequenceEqual("error"u8)) record.Error = Json.Text(value);
            else if (name.SequenceEqual("cwd"u8)) record.Cwd = Json.Text(value);
            else if (name.SequenceEqual("relocatedCwd"u8)) record.Cwd = Json.Text(value);
            else if (name.SequenceEqual("entrypoint"u8)) record.Entrypoint = Json.Text(value);
            else if (name.SequenceEqual("permissionMode"u8)) record.PermissionMode = Json.Text(value);
            else if (name.SequenceEqual("turnOrigin"u8)) turnOrigin = Json.Text(value);
            else if (name.SequenceEqual("operation"u8)) operation = Json.Text(value);
            else if (name.SequenceEqual("content"u8)) content = value;
            else if (name.SequenceEqual("customTitle"u8) || name.SequenceEqual("agentName"u8) || name.SequenceEqual("aiTitle"u8)) title = Json.Text(value);
        }
        if (type is null || side) return;

        switch (type)
        {
            case "user":
                if (hidden) return;
                ReadContent(MessageContent(message, ref messageStart, record), offset: record.Offset + messageStart, record, isPerson: true);
                record.Kind = UserKind(record, ReadOrigin(origin), meta, turnOrigin);
                break;

            case "assistant":
                ReadContent(MessageContent(message, ref messageStart, record), offset: record.Offset + messageStart, record, isPerson: false);
                if (record.Model == ProgramItself && !apiError)
                {
                    record.Text = "";
                    return;
                }
                record.Kind = RecordKind.Claude;
                if (apiError) record.Text = Failures.Sentence(record.Error ??= "unknown");
                else record.Error = null;
                break;

            case "attachment":
                ReadQueuedCommand(attachment, record.Offset + attachmentStart, record);
                break;

            case "queue-operation":
                if (operation == "enqueue" && Json.Text(content) is { Length: > 0 } words)
                {
                    record.Kind = RecordKind.Enqueued;
                    record.Text = words;
                }
                break;

            case "custom-title": SetTitle(RecordKind.CustomTitle); break;
            case "agent-name": SetTitle(RecordKind.AgentName); break;
            case "ai-title": SetTitle(RecordKind.AiTitle); break;
            case "relocated": record.Kind = RecordKind.Relocated; break;
            case "permission-mode": break; // the mode alone is read above

            default:
                if (!NotNeeded.Contains(type)) record.Kind = RecordKind.Unknown;
                break;
        }

        void SetTitle(RecordKind kind)
        {
            if (string.IsNullOrWhiteSpace(title)) return;
            record.Kind = kind;
            record.Text = title.Trim();
        }
    }

    private static ReadOnlySpan<byte> MessageContent(ReadOnlySpan<byte> message, ref int start, SessionRecord record)
    {
        ReadOnlySpan<byte> content = default;
        var at = start;
        var fields = new JsonProperties(message);
        while (fields.Next())
        {
            if (fields.Name.SequenceEqual("id"u8)) record.ReplyId = Json.Text(fields.Value);
            else if (fields.Name.SequenceEqual("model"u8)) record.Model = Json.Text(fields.Value);
            else if (fields.Name.SequenceEqual("stop_reason"u8)) record.StopReason = Json.Text(fields.Value);
            else if (fields.Name.SequenceEqual("content"u8)) { content = fields.Value; at = start + fields.ValueStart; }
        }
        start = at;
        return content;
    }

    /// <summary>A message typed while Claude was working is stored only here.</summary>
    private static void ReadQueuedCommand(ReadOnlySpan<byte> attachment, long offset, SessionRecord record)
    {
        string? type = null, source = null;
        ReadOnlySpan<byte> prompt = default, origin = default;
        var promptStart = 0;
        var meta = false;
        var fields = new JsonProperties(attachment);
        while (fields.Next())
        {
            if (fields.Name.SequenceEqual("type"u8)) type = Json.Text(fields.Value);
            else if (fields.Name.SequenceEqual("prompt"u8)) { prompt = fields.Value; promptStart = fields.ValueStart; }
            else if (fields.Name.SequenceEqual("origin"u8)) origin = fields.Value;
            else if (fields.Name.SequenceEqual("isMeta"u8)) meta = Json.IsTrue(fields.Value);
            else if (fields.Name.SequenceEqual("source_uuid"u8)) source = Json.Text(fields.Value);
        }
        if (type != "queued_command") return;
        record.Queued = true;
        record.Id = source ?? record.Id;
        ReadContent(prompt, offset + promptStart, record, isPerson: true);
        record.Kind = UserKind(record, ReadOrigin(origin), meta, turnOrigin: null);
    }

    /// <summary>
    /// Who wrote a "user" record. The person's own words say so (origin "human") in recent files; older files and
    /// programs that call Claude leave the origin out, and there the wrappers of commands are recognized by their tag.
    /// </summary>
    private static RecordKind UserKind(SessionRecord record, Origin? origin, bool meta, string? turnOrigin)
    {
        if (origin is { } from)
        {
            switch (from.Kind)
            {
                case "human": return meta ? RecordKind.Nothing : WithWords(RecordKind.Person);
                case "peer" when from.IsReport: return RecordKind.Trigger;
                case "peer":
                    record.Text = Clean(from.Body ?? record.Text);
                    record.NoteId = from.NoteId;
                    return WithWords(RecordKind.Note);
                default: return RecordKind.Trigger;
            }
        }
        if (record.Results.Count > 0) return RecordKind.ToolResults;
        if (meta) return RecordKind.Nothing;
        if (record.Text.StartsWith(InterruptedMark, StringComparison.Ordinal)) return RecordKind.Interrupted;
        if (record.Text.StartsWith('<')) return RecordKind.Nothing;
        return turnOrigin is "host_synthetic" or "task_notification" ? RecordKind.Trigger : WithWords(RecordKind.Person);

        RecordKind WithWords(RecordKind kind) => record.Text.Length > 0 || record.Pictures.Count > 0 ? kind : RecordKind.Nothing;
    }

    private readonly record struct Origin(string? Kind, string? Body, string? NoteId, bool IsReport);

    private static Origin? ReadOrigin(ReadOnlySpan<byte> origin)
    {
        string? kind = null, body = null, noteId = null;
        var report = false;
        var fields = new JsonProperties(origin);
        while (fields.Next())
        {
            if (fields.Name.SequenceEqual("kind"u8)) kind = Json.Text(fields.Value);
            else if (fields.Name.SequenceEqual("body"u8)) body = Json.Text(fields.Value);
            else if (fields.Name.SequenceEqual("msg_id"u8)) noteId = Json.Text(fields.Value);
            else if (fields.Name.SequenceEqual("handback"u8)) report = Json.IsTrue(fields.Value);
        }
        return kind is null ? null : new Origin(kind, body, noteId, report);
    }

    private static void ReadContent(ReadOnlySpan<byte> content, long offset, SessionRecord record, bool isPerson)
    {
        if (Json.Text(content) is { } whole)
        {
            record.Text = isPerson ? Clean(whole) : whole.Trim();
            return;
        }
        var text = new StringBuilder();
        var blocks = new JsonItems(content);
        while (blocks.Next()) ReadBlock(blocks.Value, offset + blocks.ValueStart, record, text, isPerson);
        record.Text = text.ToString().Trim();
    }

    private static void ReadBlock(ReadOnlySpan<byte> block, long offset, SessionRecord record, StringBuilder text, bool isPerson)
    {
        string? type = null, id = null, name = null, words = null, resultOf = null;
        ReadOnlySpan<byte> input = default, source = default, inner = default;
        int sourceStart = 0, innerStart = 0;
        var fields = new JsonProperties(block);
        while (fields.Next())
        {
            if (fields.Name.SequenceEqual("type"u8)) type = Json.Text(fields.Value);
            else if (fields.Name.SequenceEqual("text"u8)) words = Json.Text(fields.Value);
            else if (fields.Name.SequenceEqual("id"u8)) id = Json.Text(fields.Value);
            else if (fields.Name.SequenceEqual("name"u8)) name = Json.Text(fields.Value);
            else if (fields.Name.SequenceEqual("input"u8)) input = fields.Value;
            else if (fields.Name.SequenceEqual("source"u8)) { source = fields.Value; sourceStart = fields.ValueStart; }
            else if (fields.Name.SequenceEqual("tool_use_id"u8)) resultOf = Json.Text(fields.Value);
            else if (fields.Name.SequenceEqual("content"u8)) { inner = fields.Value; innerStart = fields.ValueStart; }
        }
        switch (type)
        {
            case "text" when words is not null:
                if (isPerson) words = Clean(words);
                if (words.Length == 0) break;
                if (text.Length > 0) text.Append("\n\n");
                text.Append(words);
                break;

            case "image":
                ReadPicture(source, offset + sourceStart, record);
                break;

            case "tool_use" when id is not null && name is not null:
                record.Tools.Add(ToolReader.Read(id, name, input));
                break;

            case "tool_result" when resultOf is not null:
                record.Results.Add(resultOf);
                if (!Json.IsArray(inner)) break;
                var items = new JsonItems(inner);
                // Only the pictures of a result are of interest: its text is not part of the conversation.
                while (items.Next()) ReadBlock(items.Value, offset + innerStart + items.ValueStart, record, new StringBuilder(), isPerson: false);
                break;
        }
    }

    private static void ReadPicture(ReadOnlySpan<byte> source, long offset, SessionRecord record)
    {
        var fields = new JsonProperties(source);
        while (fields.Next())
        {
            if (!fields.Name.SequenceEqual("data"u8) || !Json.IsString(fields.Value)) continue;
            var data = fields.Value[1..^1];
            // Base64 never needs a backslash: with one, the bytes in the file would not be the picture.
            var size = data.Contains((byte)'\\') ? default : PictureSize.OfBase64(data);
            record.Pictures.Add(new InlinePicture(offset + fields.ValueStart + 1, data.Length, size));
        }
    }

    /// <summary>What the person typed, without the context that the desktop app puts in front and without the marks around pasted text.</summary>
    private static string Clean(string text) => PastedMarks().Replace(LeadingReminders().Replace(text, ""), "").Trim();

    [GeneratedRegex(@"\A(\s*<system-reminder>.*?</system-reminder>)+", RegexOptions.Singleline)]
    private static partial Regex LeadingReminders();

    [GeneratedRegex("</?pasted_content[^>]*>")]
    private static partial Regex PastedMarks();
}
