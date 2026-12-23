using System.ComponentModel;
using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using ModelContextProtocol.Protocol;
using ModelContextProtocol.Server;

namespace YnaLab.Bridge.Call;

/// <summary>What only the phone can do: agenda, alarms, pages of the app. Changes have been approved before.</summary>
[McpServerToolType]
internal sealed class PhoneTools(CurrentCall current)
{
    private const string DayFormat = "yyyy-MM-dd", Moment = "Ora del telefono, così: 2026-12-23T15:00";
    private const string CheckAgenda = "agenda_list", CheckAlarms = "alarms_list";
    private static readonly string[] Sections = ["claude", "pc", "agenda", "alarms", "music", "photos"];

    [McpServerTool(Name = "agenda_list", ReadOnly = true), Description("Gli impegni nell'agenda dell'utente.")]
    public async Task<CallToolResult> Agenda(
        [Description("Primo giorno, così: 2026-12-22. Senza: oggi")] string? from = null,
        [Description("Ultimo giorno. Senza: sei giorni dopo")] string? to = null,
        CancellationToken ct = default)
    {
        if (current.Find() is not { } call) return Reply.NoCall;
        var first = call.Memory.Today;
        if (from is not null && !IsDay(from, out first)) return Reply.Error("Giorno non valido: scrivilo così, 2026-12-22.");
        var last = first.AddDays(6);
        if (to is not null && !IsDay(to, out last)) return Reply.Error("Giorno non valido: scrivilo così, 2026-12-22.");

        var answer = await call.AskPhoneAsync("agenda_list", new JsonObject { ["from"] = Day(first), ["to"] = Day(last) }, ct);
        if (!answer.Ok) return Failed(answer, CheckAgenda);
        var events = Json.List(answer.Result, "events").Select(PhoneAnswers.Event).OfType<AgendaEvent>().OrderBy(e => e.Start).ToList();
        foreach (var e in events) call.Memory.Remember(e);
        return Reply.Text(events.Count == 0
            ? "Nessun impegno in quei giorni."
            : Material.Wrap("agenda", string.Join('\n', events.Select(e => PhoneAnswers.Describe(e, call.Memory.Today)))));
    }

    [McpServerTool(Name = "agenda_add"), Description("Mette un impegno in agenda.")]
    public async Task<CallToolResult> AddEvent(
        string title,
        [Description(Moment)] string start,
        [Description("Senza: un'ora dopo l'inizio")] string? end = null,
        bool priority = false,
        string? notes = null,
        [Description("Quanti minuti prima avvisare")] int? reminderMinutes = null,
        CancellationToken ct = default)
    {
        if (current.Find() is not { } call) return Reply.NoCall;
        var args = new JsonObject { ["title"] = title, ["start"] = start, ["end"] = end, ["priority"] = priority, ["notes"] = notes ?? "", ["reminderMinutes"] = reminderMinutes };
        var answer = await call.AskPhoneAsync("agenda_add", args, ct);
        if (!answer.Ok) return Failed(answer, CheckAgenda);
        if (Json.Text(answer.Result, "id") is not { } id) return Reply.Text("Fatto.");
        args["id"] = id;
        if (PhoneAnswers.Event(JsonSerializer.SerializeToElement(args)) is { } added) call.Memory.Remember(added);
        return Reply.Text($"Fatto (id {id}).");
    }

    [McpServerTool(Name = "agenda_update"), Description("Cambia un impegno dell'agenda. Indica solo quello che cambia.")]
    public async Task<CallToolResult> UpdateEvent(
        [Description("Da agenda_list")] string id,
        string? title = null,
        [Description(Moment)] string? start = null,
        [Description(Moment)] string? end = null,
        bool? priority = null,
        bool? done = null,
        string? notes = null,
        int? reminderMinutes = null,
        CancellationToken ct = default)
    {
        if (current.Find() is not { } call) return Reply.NoCall;
        var args = new JsonObject { ["id"] = id };
        if (title is not null) args["title"] = title;
        if (start is not null) args["start"] = start;
        if (end is not null) args["end"] = end;
        if (priority is not null) args["priority"] = priority;
        if (done is not null) args["done"] = done;
        if (notes is not null) args["notes"] = notes;
        if (reminderMinutes is not null) args["reminderMinutes"] = reminderMinutes;
        var answer = await call.AskPhoneAsync("agenda_update", args, ct);
        if (!answer.Ok) return Failed(answer, CheckAgenda);
        if (call.Memory.Event(id) is { } e)
        {
            call.Memory.Remember(e with
            {
                Title = title ?? e.Title,
                Start = AgendaApproval.TryTime(start, out var s) ? s : e.Start,
                End = AgendaApproval.TryTime(end, out var f) ? f : e.End,
                Priority = priority ?? e.Priority,
                Done = done ?? e.Done,
                Notes = notes ?? e.Notes,
            });
        }
        return Reply.Text("Fatto.");
    }

    [McpServerTool(Name = "agenda_delete"), Description("Cancella un impegno dall'agenda.")]
    public Task<CallToolResult> DeleteEvent([Description("Da agenda_list")] string id, CancellationToken ct = default) =>
        DoAsync("agenda_delete", new JsonObject { ["id"] = id }, CheckAgenda, ct);

    [McpServerTool(Name = "alarms_list", ReadOnly = true), Description("Le sveglie del telefono.")]
    public async Task<CallToolResult> Alarms(CancellationToken ct = default)
    {
        if (current.Find() is not { } call) return Reply.NoCall;
        var answer = await call.AskPhoneAsync("alarms_list", [], ct);
        if (!answer.Ok) return Failed(answer, CheckAlarms);
        var alarms = Json.List(answer.Result, "alarms").Select(PhoneAnswers.Alarm).OfType<AlarmClock>().OrderBy(a => (a.Hour, a.Minute)).ToList();
        foreach (var a in alarms) call.Memory.Remember(a);
        return Reply.Text(alarms.Count == 0 ? "Nessuna sveglia." : Material.Wrap("sveglie", string.Join('\n', alarms.Select(PhoneAnswers.Describe))));
    }

    [McpServerTool(Name = "alarm_add"), Description("Mette una sveglia sul telefono.")]
    public async Task<CallToolResult> AddAlarm(
        [Description("Da 0 a 23")] int hour,
        int minute,
        [Description("I giorni in cui si ripete: 1 domenica, 2 lunedì, fino a 7 sabato. Senza: una volta sola")] int[]? weekdays = null,
        string label = "Sveglia",
        CancellationToken ct = default)
    {
        if (current.Find() is not { } call) return Reply.NoCall;
        var days = weekdays ?? [];
        var args = new JsonObject { ["hour"] = hour, ["minute"] = minute, ["weekdays"] = new JsonArray([.. days.Select(d => JsonValue.Create(d))]), ["label"] = label };
        var answer = await call.AskPhoneAsync("alarm_add", args, ct);
        if (!answer.Ok) return Failed(answer, CheckAlarms);
        if (Json.Text(answer.Result, "id") is not { } id) return Reply.Text("Fatto.");
        call.Memory.Remember(new AlarmClock(id, hour, minute, days, Material.Line(label, 80), true));
        // Without days it rings at the next 07:30, that may be today: Claude says which one to the user.
        var today = TimeOnly.FromDateTime(call.Memory.Now.DateTime) < new TimeOnly(hour, minute);
        var once = days.Length == 0 ? $" Suona {(today ? "oggi" : "domani")} alle {hour:00}:{minute:00}, una volta sola." : "";
        return Reply.Text($"Fatto (id {id}).{once}");
    }

    [McpServerTool(Name = "alarm_set_enabled"), Description("Accende o spegne una sveglia.")]
    public Task<CallToolResult> SwitchAlarm([Description("Da alarms_list")] string id, bool enabled, CancellationToken ct = default) =>
        DoAsync("alarm_set_enabled", new JsonObject { ["id"] = id, ["enabled"] = enabled }, CheckAlarms, ct);

    [McpServerTool(Name = "alarm_delete"), Description("Cancella una sveglia.")]
    public Task<CallToolResult> DeleteAlarm([Description("Da alarms_list")] string id, CancellationToken ct = default) =>
        DoAsync("alarm_delete", new JsonObject { ["id"] = id }, CheckAlarms, ct);

    [McpServerTool(Name = "app_open"), Description("Apre una pagina dell'app sul telefono: claude (le chat), pc, agenda, alarms (sveglie), music o photos.")]
    public Task<CallToolResult> OpenPage(string section, CancellationToken ct = default) => Sections.Contains(section)
        ? DoAsync("app_open", new JsonObject { ["section"] = section }, null, ct)
        : Task.FromResult(Reply.Error($"Questa pagina non c'è. Ci sono: {string.Join(", ", Sections)}."));

    private async Task<CallToolResult> DoAsync(string op, JsonObject args, string? check, CancellationToken ct)
    {
        if (current.Find() is not { } call) return Reply.NoCall;
        var answer = await call.AskPhoneAsync(op, args, ct);
        return answer.Ok ? Reply.Text("Fatto.") : Failed(answer, check);
    }

    private static CallToolResult Failed(PhoneAnswer answer, string? check) => Reply.Error(answer.Error switch
    {
        "not_authorized" => "Non è stato fatto: sul telefono manca il permesso. Si dà nelle Impostazioni dell'iPhone, alla voce YNA Lab.",
        "not_found" => "Non è stato fatto: sul telefono non c'è più.",
        "invalid" => "Non è stato fatto: il telefono non accetta questi dati.",
        PhoneAnswer.NoAnswer when check is not null => $"Il telefono non ha risposto: non so se è stato fatto. Guarda con {check} prima di dire com'è andata.",
        PhoneAnswer.NoAnswer => "Il telefono non ha risposto: non so se è stato fatto.",
        _ => "Il telefono non ci è riuscito.",
    });

    private static bool IsDay(string text, out DateOnly day) => DateOnly.TryParseExact(text, DayFormat, CultureInfo.InvariantCulture, DateTimeStyles.None, out day);

    private static string Day(DateOnly day) => day.ToString(DayFormat, CultureInfo.InvariantCulture);
}
