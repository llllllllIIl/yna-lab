using System.Text.Json;
using System.Text.Json.Nodes;
using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Call;

/// <summary>Reads values that may be missing or of another kind.</summary>
internal static class Json
{
    public static string? Text(JsonElement e, string name) => StreamJsonParser.Str(e, name);

    public static JsonElement? Get(JsonElement e, string name) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(name, out var v) ? v : null;

    public static int? Int(JsonElement e, string name) => Get(e, name) is { ValueKind: JsonValueKind.Number } v && v.TryGetInt32(out var n) ? n : null;

    public static bool? Bool(JsonElement e, string name) => Get(e, name)?.ValueKind switch
    {
        JsonValueKind.True => true,
        JsonValueKind.False => false,
        _ => null,
    };

    public static bool IsTrue(JsonElement e, string name) => Bool(e, name) == true;

    public static IReadOnlyList<JsonElement> List(JsonElement e, string name) =>
        Get(e, name) is { ValueKind: JsonValueKind.Array } v ? v.EnumerateArray().ToList() : [];

    public static JsonObject Copy(JsonElement e) => e.ValueKind == JsonValueKind.Object ? JsonObject.Create(e)! : [];
}
