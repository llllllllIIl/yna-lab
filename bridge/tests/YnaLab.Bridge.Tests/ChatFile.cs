using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace YnaLab.Bridge.Tests;

/// <summary>Writes a session file the way Claude Code does, line by line, with invented words.</summary>
public sealed class ChatFile
{
    public const string Reminder = "<system-reminder>\nContesto messo dall'app.\n</system-reminder>";
    private static readonly JsonSerializerOptions AsClaudeCode = new() { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
    private int _count;

    public ChatFile(string projectsDir, string? id = null, string cwd = @"C:\Lavori\Rendering", DateTimeOffset? start = null, string entrypoint = "claude-desktop")
    {
        Id = id ?? Guid.NewGuid().ToString();
        Cwd = cwd;
        Entrypoint = entrypoint;
        Now = start ?? new DateTimeOffset(2026, 12, 22, 9, 0, 0, TimeSpan.Zero);
        var folder = System.IO.Path.Combine(projectsDir, string.Concat(cwd.Select(c => char.IsAsciiLetterOrDigit(c) ? c : '-')));
        Directory.CreateDirectory(folder);
        Path = System.IO.Path.Combine(folder, Id + ".jsonl");
    }

    public string Id { get; }
    public string Path { get; }
    public string Cwd { get; set; }
    public string Entrypoint { get; set; }

    /// <summary>The time written in the next records.</summary>
    public DateTimeOffset Now { get; set; }

    public ChatFile After(double seconds)
    {
        Now = Now.AddSeconds(seconds);
        return this;
    }

    public void Raw(string text) => File.AppendAllText(Path, text);

    public void Line(JsonObject record) => Raw(record.ToJsonString(AsClaudeCode) + "\n");

    /// <param name="id">The id chosen by the program that sent the message.</param>
    public string Human(string text, bool withReminder = true, string? id = null)
    {
        var content = new JsonArray();
        if (withReminder) content.Add(TextBlock(Reminder));
        content.Add(TextBlock(text));
        return Record("user", content, r =>
        {
            r["origin"] = new JsonObject { ["kind"] = "human" };
            if (id is not null) r["uuid"] = id;
        });
    }

    /// <summary>What Claude Code writes as soon as a message or a note reaches a busy chat.</summary>
    public void Enqueue(string text) => Line(new JsonObject { ["type"] = "queue-operation", ["operation"] = "enqueue", ["content"] = text });

    /// <summary>Typed while Claude was working.</summary>
    public string Queued(string text, string kind = "human") => Common(new JsonObject
    {
        ["type"] = "attachment",
        ["attachment"] = new JsonObject
        {
            ["type"] = "queued_command",
            ["prompt"] = new JsonArray(TextBlock(Reminder), TextBlock(text)),
            ["origin"] = new JsonObject { ["kind"] = kind },
            ["commandMode"] = "prompt",
        },
    });

    public string Note(string body, string noteId = "n1") => Record("user", $"Another Claude session sent a message:\n<cross-session-message>\n{body}\n</cross-session-message>", r =>
    {
        r["isMeta"] = true;
        r["origin"] = new JsonObject { ["kind"] = "peer", ["body"] = body, ["msg_id"] = noteId, ["name"] = "altra" };
    });

    public string TaskDone() => Record("user", "<task-notification>fatto</task-notification>", r => r["origin"] = new JsonObject { ["kind"] = "task-notification" });

    public string Claude(string text, string? stop = "end_turn") => Assistant(new JsonArray(TextBlock(text)), stop);

    public string Tool(string name, object? input = null, string? id = null) => Assistant(new JsonArray(new JsonObject
    {
        ["type"] = "tool_use",
        ["id"] = id ?? $"tool{_count}",
        ["name"] = name,
        ["input"] = JsonSerializer.SerializeToNode(input ?? new { }),
    }), "tool_use");

    public string Result(string toolId, params byte[][] pictures)
    {
        var content = new JsonArray(TextBlock("esito"));
        foreach (var picture in pictures) content.Add(ImageBlock(picture));
        return Record("user", new JsonArray(new JsonObject { ["type"] = "tool_result", ["tool_use_id"] = toolId, ["content"] = content }), _ => { });
    }

    public string Assistant(JsonArray content, string? stop, string? replyId = null, Action<JsonObject>? more = null) => Common(new JsonObject
    {
        ["message"] = new JsonObject
        {
            ["id"] = replyId ?? $"msg{_count}",
            ["role"] = "assistant",
            ["content"] = content,
            ["stop_reason"] = stop,
        },
        ["type"] = "assistant",
    }, more);

    public string Error(string error, string text = "API Error") => Assistant(new JsonArray(TextBlock(text)), "stop_sequence", more: r =>
    {
        r["isApiErrorMessage"] = true;
        r["error"] = error;
    });

    /// <summary>A line that the program writes in Claude's place, to close a conversation left halfway.</summary>
    public string Filler() => Assistant(new JsonArray(TextBlock("No response requested.")), "stop_sequence", more: r => r["message"]!["model"] = "<synthetic>");

    public string Interrupted() => Record("user", new JsonArray(TextBlock("[Request interrupted by user]")), _ => { });

    public string Record(string type, JsonNode content, Action<JsonObject> more) => Common(new JsonObject
    {
        ["type"] = type,
        ["message"] = new JsonObject { ["role"] = type, ["content"] = content },
    }, more);

    public static JsonObject TextBlock(string text) => new() { ["type"] = "text", ["text"] = text };

    public static JsonObject ImageBlock(byte[] picture, string type = "image/png") => new()
    {
        ["type"] = "image",
        ["source"] = new JsonObject { ["type"] = "base64", ["media_type"] = type, ["data"] = Convert.ToBase64String(picture) },
    };

    private string Common(JsonObject record, Action<JsonObject>? more = null)
    {
        _count++;
        var uuid = Guid.NewGuid().ToString();
        record["uuid"] = uuid;
        record["timestamp"] = Now.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'");
        record["cwd"] = Cwd;
        record["entrypoint"] = Entrypoint;
        record["isSidechain"] = false;
        more?.Invoke(record);
        Line(record);
        return (string)record["uuid"]!;
    }

    public long Length => new FileInfo(Path).Length;

    public string ReadAll() => File.ReadAllText(Path, Encoding.UTF8);
}

/// <summary>A throwaway folder.</summary>
public sealed class TempFolder : IDisposable
{
    public string Path { get; } = Directory.CreateDirectory(System.IO.Path.Combine(System.IO.Path.GetTempPath(), "ynalab-tests", Guid.NewGuid().ToString("N"))).FullName;

    public string this[string name] => System.IO.Path.Combine(Path, name);

    public void Dispose()
    {
        try { Directory.Delete(Path, true); } catch (IOException) { }
    }
}

/// <summary>Small real pictures, drawn on the spot.</summary>
public static class TestPicture
{
    public static byte[] Png(int width = 40, int height = 30) => Draw(width, height, System.Drawing.Imaging.ImageFormat.Png);

    public static byte[] Jpeg(int width = 40, int height = 30) => Draw(width, height, System.Drawing.Imaging.ImageFormat.Jpeg);

    /// <summary>A JPEG whose EXIF says how to turn it (6 = a quarter turn clockwise).</summary>
    public static byte[] TurnedJpeg(int width, int height, ushort orientation)
    {
        byte[] exif = [0xFF, 0xE1, 0, 34, .. "Exif\0\0"u8, .. "II"u8, 42, 0, 8, 0, 0, 0, 1, 0, 0x12, 0x01, 3, 0, 1, 0, 0, 0, (byte)orientation, 0, 0, 0, 0, 0, 0, 0];
        var jpeg = Jpeg(width, height);
        return [.. jpeg[..2], .. exif, .. jpeg[2..]];
    }

    private static byte[] Draw(int width, int height, System.Drawing.Imaging.ImageFormat format)
    {
        using var bitmap = new System.Drawing.Bitmap(width, height);
        using (var g = System.Drawing.Graphics.FromImage(bitmap))
        {
            g.Clear(System.Drawing.Color.SteelBlue);
            g.FillRectangle(System.Drawing.Brushes.Gold, 0, 0, width / 2, height / 2);
        }
        using var stream = new MemoryStream();
        bitmap.Save(stream, format);
        return stream.ToArray();
    }
}
