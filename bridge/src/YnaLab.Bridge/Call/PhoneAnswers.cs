using System.Text.Json;

namespace YnaLab.Bridge.Call;

/// <summary>Reads the appointments and the alarms that the phone sends, and writes them for Claude.</summary>
internal static class PhoneAnswers
{
    private const int LongestTitle = 80, LongestNotes = 200;

    public static AgendaEvent? Event(JsonElement e)
    {
        if (Json.Text(e, "id") is not { } id || !AgendaApproval.TryTime(Json.Text(e, "start"), out var start)) return null;
        if (!AgendaApproval.TryTime(Json.Text(e, "end"), out var end)) end = start.AddHours(1);
        return new AgendaEvent(id, Material.Line(Json.Text(e, "title"), LongestTitle), start, end, Json.IsTrue(e, "priority"), Json.IsTrue(e, "done"), Material.Line(Json.Text(e, "notes"), LongestNotes));
    }

    public static AlarmClock? Alarm(JsonElement e)
    {
        if (Json.Text(e, "id") is not { } id || Json.Int(e, "hour") is not (>= 0 and <= 23) || Json.Int(e, "minute") is not (>= 0 and <= 59)) return null;
        var days = Json.List(e, "weekdays").Where(d => d.ValueKind == JsonValueKind.Number).Select(d => d.GetInt32()).ToList();
        return new AlarmClock(id, Json.Int(e, "hour")!.Value, Json.Int(e, "minute")!.Value, days, Material.Line(Json.Text(e, "label"), LongestTitle), Json.IsTrue(e, "enabled"));
    }

    /// <summary>oggi 15:00-15:30 Dentista (importante, id e1)</summary>
    public static string Describe(AgendaEvent e, DateOnly today)
    {
        var marks = (e.Priority ? "importante, " : "") + (e.Done ? "fatto, " : "");
        var notes = string.IsNullOrEmpty(e.Notes) ? "" : $", note: {e.Notes}";
        return $"{SpokenTime.Day(DateOnly.FromDateTime(e.Start), today)} {e.Start:HH:mm}-{e.End:HH:mm} {e.Title}{notes} ({marks}id {e.Id})";
    }

    public static string Describe(AlarmClock a)
    {
        var days = SpokenTime.Weekdays(a.Weekdays);
        return $"{a.Hour:00}:{a.Minute:00} {a.Label}, {(days.Length > 0 ? days : "una volta sola")}, {(a.Enabled ? "accesa" : "spenta")} (id {a.Id})";
    }
}
