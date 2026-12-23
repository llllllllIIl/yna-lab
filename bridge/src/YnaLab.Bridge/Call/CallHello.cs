using System.Text.Json;

namespace YnaLab.Bridge.Call;

/// <summary>The first message of the phone.</summary>
internal sealed record CallHello(string CallId, string Mode, int LastSeq, string? Model, string? Voice, JsonElement Context)
{
    /// <summary>Null when it is not a "hello" that this bridge understands.</summary>
    public static CallHello? Read(JsonElement message)
    {
        if (Json.Text(message, "type") != "hello" || !Guid.TryParse(Json.Text(message, "callId"), out var id)) return null;
        return new CallHello(
            id.ToString(),
            OneOf(Json.Text(message, "mode"), "phone", "briefing") ?? "pc",
            Math.Max(0, Json.Int(message, "lastSeq") ?? 0),
            OneOf(Json.Text(message, "model"), "smart", "fast"),
            Json.Text(message, "voice") is { Length: > 0 } voice ? voice : null,
            Json.Get(message, "context") ?? default);
    }

    private static string? OneOf(string? value, params ReadOnlySpan<string> known) => value is not null && known.Contains(value) ? value : null;
}
