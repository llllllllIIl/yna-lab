using System.Globalization;
using System.Text.Json;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Call;

/// <summary>
/// What Claude has to know before a sentence: time, what the user is looking at, chats, agenda. The first block says
/// everything, the next ones only what changed.
/// </summary>
internal sealed class ContextBlock(CallMemory memory, IChatCatalog chats)
{
    private const int ChatsShown = 8, EventsShown = 25, LongestTitle = 80;
    private static readonly CultureInfo Italian = CultureInfo.GetCultureInfo("it-IT");

    private readonly Dictionary<string, string> _told = [];
    private bool _first = true;
    private string _view = "pc";
    private int _screen;
    private string? _agenda;

    /// <summary>pc, phone or briefing.</summary>
    public string Mode { get; set; } = "pc";

    /// <summary>Claude forgot everything: the next block says it all again.</summary>
    public void Restart()
    {
        _first = true;
        _told.Clear();
    }

    /// <summary>Takes note of the "context" of a message. A field that is missing did not change.</summary>
    public void Update(JsonElement context)
    {
        if (DateTimeOffset.TryParse(Json.Text(context, "now"), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var now)) memory.PhoneTime(now);
        if (Json.Text(context, "view") is { } view) _view = view;
        if (Json.Int(context, "screen") is { } screen and >= 0) _screen = screen;
        if (Json.Get(context, "chat") is { } chat) memory.OpenChat = chat.ValueKind == JsonValueKind.String ? chat.GetString() : null;
        if (Json.Get(context, "agenda") is { ValueKind: JsonValueKind.Array } agenda) _agenda = Agenda(agenda);
    }

    /// <summary>The block for the next sentence.</summary>
    public string Next()
    {
        var parts = new List<string>();
        var now = memory.Now;
        Tell(parts, "mode", $"Modo: {Mode switch { "phone" => "iPhone", "briefing" => "mattino", _ => "computer" }}");
        parts.Add(_first ? now.ToString("dddd d MMMM yyyy, 'ore' H:mm", Italian) : now.ToString("'Ore' H:mm", Italian));
        Tell(parts, "view", _view switch
        {
            "phone" => "L'utente ti mostra lo schermo dell'iPhone",
            "camera" => "L'utente ti mostra quello che inquadra l'iPhone",
            "none" => "L'utente non sta guardando nessuno schermo",
            _ => $"L'utente guarda lo schermo {_screen} del PC",
        });
        Tell(parts, "open", memory.OpenChat is { } id && chats.Find(id) is { } open
            ? $"Chat aperta sul telefono: «{Title(open)}» ({State(open)})"
            : "Nessuna chat aperta sul telefono");
        var working = chats.List(null, 40).Where(c => c.State != ChatState.Closed).Take(ChatsShown).ToList();
        Tell(parts, "chats", working.Count == 0 ? "Nessuna chat aperta sul PC" : "Chat aperte sul PC: " + string.Join(", ", working.Select(c => $"«{Title(c)}» ({State(c)})")));
        Tell(parts, "agenda", _agenda);
        _first = false;
        return $"<contesto>{string.Join(". ", parts)}.</contesto>";
    }

    private void Tell(List<string> parts, string subject, string? text)
    {
        if (text is null || _told.GetValueOrDefault(subject) == text) return;
        _told[subject] = text;
        parts.Add(text);
    }

    private static string Title(ChatInfo chat) => Material.Line(ChatApproval.Title(chat), LongestTitle);

    private static string State(ChatInfo chat)
    {
        var state = Material.Line(ChatWords.State(chat), LongestTitle);
        return chat.Images switch { 0 => state, 1 => state + ", un'immagine", var n => $"{state}, {n} immagini" };
    }

    private string Agenda(JsonElement agenda)
    {
        var events = agenda.EnumerateArray().Select(PhoneAnswers.Event).OfType<AgendaEvent>().OrderBy(e => e.Start).ToList();
        foreach (var e in events) memory.Remember(e);
        if (events.Count == 0) return "Agenda di oggi: niente";
        var shown = events.Take(EventsShown).Select(e => PhoneAnswers.Describe(e, memory.Today));
        return "Agenda: " + string.Join("; ", shown) + (events.Count > EventsShown ? $"; e altri {events.Count - EventsShown}" : "");
    }
}
