using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace YnaLab.Bridge.Call;

/// <summary>Questions about the agenda of the phone.</summary>
internal static class AgendaApproval
{
    public const string TimeFormat = "yyyy-MM-dd'T'HH:mm";
    private static readonly string[] Accepted = [TimeFormat, "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm"];
    private const string WrongTime = "Orario non valido: scrivi i momenti così, 2026-12-23T15:00, nell'ora del telefono.";
    private const string EndsTooEarly = "La fine deve venire dopo l'inizio.";
    private const string UnknownEvent = "Non conosco questo appuntamento: prendi il suo id da agenda_list.";

    public static bool TryTime(string? text, out DateTime time) =>
        DateTime.TryParseExact(text, Accepted, CultureInfo.InvariantCulture, DateTimeStyles.None, out time);

    public static ApprovalPlan Add(JsonElement input, CallMemory memory)
    {
        var title = Json.Text(input, "title")?.Trim();
        if (string.IsNullOrEmpty(title)) return new Refuse("Manca il titolo dell'appuntamento.");
        if (!TryTime(Json.Text(input, "start"), out var start)) return new Refuse(WrongTime);
        var end = start.AddHours(1);
        if (Json.Text(input, "end") is { Length: > 0 } given && !TryTime(given, out end)) return new Refuse(WrongTime);
        if (end <= start) return new Refuse(EndsTooEarly);

        var exact = Json.Copy(input);
        exact["title"] = title;
        exact["start"] = Write(start);
        exact["end"] = Write(end);
        var details = $"{title}\nDa {start:dd/MM/yyyy HH:mm} a {end:dd/MM/yyyy HH:mm}" + (Json.Text(input, "notes") is { Length: > 0 } notes ? $"\n{notes}" : "");
        return new Ask($"Metto in agenda {title}, {When(start, memory)}?", ApprovalWriter.Shorten(details), Risk.Normal, exact);
    }

    public static ApprovalPlan Delete(JsonElement input, CallMemory memory) =>
        memory.Event(Json.Text(input, "id")) is { } e
            ? new Ask($"Cancello dall'agenda {e.Title}, {When(e.Start, memory)}?", $"{e.Title}\n{e.Start:dd/MM/yyyy HH:mm}", Risk.High, Json.Copy(input))
            : new Refuse(UnknownEvent);

    public static ApprovalPlan Update(JsonElement input, CallMemory memory)
    {
        if (memory.Event(Json.Text(input, "id")) is not { } e) return new Refuse(UnknownEvent);
        var exact = Json.Copy(input);
        var start = e.Start;
        var end = e.End;
        var moved = Json.Text(input, "start") is not null;
        if (moved)
        {
            if (!TryTime(Json.Text(input, "start"), out start)) return new Refuse(WrongTime);
            end = start + (e.End - e.Start); // moving it keeps its length
        }
        if (Json.Text(input, "end") is { } given && !TryTime(given, out end)) return new Refuse(WrongTime);
        if (end <= start) return new Refuse(EndsTooEarly);
        if (moved) exact["start"] = Write(start);
        if (moved || Json.Text(input, "end") is not null) exact["end"] = Write(end);

        var place = start.Date == e.Start.Date ? SpokenTime.At(TimeOnly.FromDateTime(start)) : $"a {When(start, memory)}";
        var changes = Changes(input, moved ? place : null, end);
        if (changes.Count == 0) return new Refuse("Non c'è niente da cambiare.");
        var question = (changes, moved, Json.Bool(input, "done")) switch
        {
            ([_], true, _) => $"Sposto {e.Title} {place}?",
            ([_], _, true) => $"Segno come fatto {e.Title}?",
            ([_], _, false) => $"Segno come ancora da fare {e.Title}?",
            _ => $"Cambio {e.Title} in agenda: {SpokenTime.And(changes)}?",
        };
        return new Ask(question, ApprovalWriter.Shorten($"{e.Title}\n{string.Join("\n", exact.Where(p => p.Key != "id").Select(Line))}"), Risk.Normal, exact);
    }

    private static List<string> Changes(JsonElement input, string? movedTo, DateTime end)
    {
        var changes = new List<string>();
        if (movedTo is not null) changes.Add($"passa {movedTo}");
        else if (Json.Text(input, "end") is not null) changes.Add($"finisce {SpokenTime.At(TimeOnly.FromDateTime(end))}");
        if (Json.Text(input, "title") is { Length: > 0 } title) changes.Add($"si chiamerà {title}");
        if (Json.Bool(input, "priority") is { } priority) changes.Add(priority ? "diventa importante" : "non è più importante");
        if (Json.Bool(input, "done") is { } done) changes.Add(done ? "è fatto" : "è ancora da fare");
        if (Json.Text(input, "notes") is not null) changes.Add("cambiano le note");
        if (Json.Int(input, "reminderMinutes") is { } minutes) changes.Add($"l'avviso arriva {minutes} minuti prima");
        return changes;
    }

    private static string When(DateTime time, CallMemory memory) =>
        $"{SpokenTime.Day(DateOnly.FromDateTime(time), memory.Today)} {SpokenTime.At(TimeOnly.FromDateTime(time))}";

    private static string Write(DateTime time) => time.ToString(TimeFormat, CultureInfo.InvariantCulture);

    private static string Line(KeyValuePair<string, JsonNode?> change) => $"{Name(change.Key)}: {change.Value}";

    private static string Name(string field) => field switch
    {
        "title" => "Titolo",
        "start" => "Inizio",
        "end" => "Fine",
        "priority" => "Importante",
        "done" => "Fatto",
        "notes" => "Note",
        "reminderMinutes" => "Avviso (minuti prima)",
        _ => field,
    };
}
