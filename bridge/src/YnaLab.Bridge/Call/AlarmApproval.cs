using System.Text.Json;

namespace YnaLab.Bridge.Call;

/// <summary>Questions about the alarms of the phone.</summary>
internal static class AlarmApproval
{
    private const string UnknownAlarm = "Non conosco questa sveglia: prendi il suo id da alarms_list.";

    public static ApprovalPlan Add(JsonElement input)
    {
        if (Json.Int(input, "hour") is not (>= 0 and <= 23) || Json.Int(input, "minute") is not (>= 0 and <= 59))
            return new Refuse("Orario non valido: hour da 0 a 23, minute da 0 a 59.");
        var days = Json.List(input, "weekdays").Select(d => d.ValueKind == JsonValueKind.Number && d.TryGetInt32(out var n) ? n : 0).Distinct().ToList();
        if (days.Any(d => d is < 1 or > 7)) return new Refuse("Giorni non validi: 1 è domenica, 2 lunedì, fino a 7 sabato.");

        var label = Json.Text(input, "label")?.Trim();
        var named = string.IsNullOrEmpty(label) || label.Equals("Sveglia", StringComparison.OrdinalIgnoreCase) ? "" : $" «{label}»";
        var time = new TimeOnly(Json.Int(input, "hour")!.Value, Json.Int(input, "minute")!.Value);
        var repeated = SpokenTime.Weekdays(days);
        return new Ask($"Metto la sveglia{named} {SpokenTime.At(time)}{(repeated.Length > 0 ? ", " + repeated : "")}?",
            $"{time:HH\\:mm}{named}\n{(repeated.Length > 0 ? repeated : "una volta sola")}", Risk.Normal, Json.Copy(input));
    }

    public static ApprovalPlan SetEnabled(JsonElement input, CallMemory memory)
    {
        if (Json.Bool(input, "enabled") is not { } on) return new Refuse("Manca enabled: true o false.");
        return About(input, memory, on ? "Riaccendo" : "Spengo", Risk.Normal);
    }

    public static ApprovalPlan Delete(JsonElement input, CallMemory memory) => About(input, memory, "Cancello", Risk.High);

    private static ApprovalPlan About(JsonElement input, CallMemory memory, string verb, Risk risk)
    {
        if (memory.Alarm(Json.Text(input, "id")) is not { } alarm) return new Refuse(UnknownAlarm);
        var time = new TimeOnly(alarm.Hour, alarm.Minute);
        return new Ask($"{verb} la sveglia {SpokenTime.Of(time)}?", $"{time:HH\\:mm} {alarm.Label}\n{SpokenTime.Weekdays(alarm.Weekdays)}".Trim(), risk, Json.Copy(input));
    }
}
