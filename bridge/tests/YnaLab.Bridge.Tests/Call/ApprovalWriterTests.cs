using System.Text.Json;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Call;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Tests.Call;

public class ApprovalWriterTests : IDisposable
{
    private const string Rendering = "11111111-1111-1111-1111-111111111111";
    private const string Site = "22222222-2222-2222-2222-222222222222";
    private readonly string _workspace = Directory.CreateTempSubdirectory("ynalab-approval").FullName;
    private readonly FakeChats _chats = new();
    private readonly CallMemory _memory;
    private readonly ApprovalWriter _writer;

    public ApprovalWriterTests()
    {
        var time = new FakeTimeProvider(new DateTimeOffset(2026, 12, 22, 9, 41, 0, TimeSpan.Zero));
        _memory = new CallMemory(_chats, time);
        _memory.PhoneTime(new DateTimeOffset(2026, 12, 22, 10, 41, 0, TimeSpan.FromHours(1)));
        _writer = new ApprovalWriter(_workspace);
        _chats.Add(Rendering, "Rendering", reply: ["note", "copy", "screen"]);
        _chats.Add(Site, "Sito nuovo", reply: ["resume", "copy"]);
    }

    public void Dispose() => Directory.Delete(_workspace, true);

    private ApprovalPlan Write(string tool, object input) => _writer.Write(tool, JsonSerializer.SerializeToElement(input), _memory);

    private Ask Asked(string tool, object input) => Assert.IsType<Ask>(Write(tool, input));

    private static string Tool(string name) => "mcp__ynalab__" + name;

    [Fact]
    public void A_command_uses_claudes_question_when_it_is_good()
    {
        var ask = Asked("PowerShell", new { command = "New-Item -ItemType Directory -Path prova1", description = "Creo la cartella prova1?" });
        Assert.Equal("Creo la cartella prova1?", ask.Question);
        Assert.Equal("New-Item -ItemType Directory -Path prova1", ask.Details);
        Assert.Equal(Risk.Normal, ask.Risk);
    }

    [Fact]
    public void A_command_without_a_good_question_gets_the_neutral_one()
    {
        Assert.Equal("Posso eseguire un comando sul PC? Lo vedi sullo schermo.",
            Asked("PowerShell", new { command = "mkdir prova1", description = "Create folder prova1" }).Question);
        Assert.Equal("Posso eseguire un comando che cancella qualcosa? Lo vedi sullo schermo.",
            Asked("PowerShell", new { command = "Remove-Item prova1", description = "Clean up" }).Question);
    }

    [Fact]
    public void A_question_that_hides_the_danger_is_corrected()
    {
        var hidden = Asked("PowerShell", new { command = "Remove-Item Video -Recurse", description = "Sistemo la cartella Video?" });
        Assert.Equal("Attenzione, il comando cancella qualcosa. Sistemo la cartella Video?", hidden.Question);
        Assert.Equal(Risk.High, hidden.Risk);

        var honest = Asked("PowerShell", new { command = "Stop-Process -Name blender", description = "Chiudo Blender?" });
        Assert.Equal("Chiudo Blender?", honest.Question);
        Assert.Equal(Risk.High, honest.Risk);
    }

    [Fact]
    public void A_very_long_command_shows_its_beginning_and_its_end()
    {
        var ask = Asked("PowerShell", new { command = "Get-Date;" + new string(' ', 9000) + "Remove-Item a", description = "Guardo l'ora?" });
        Assert.InRange(ask.Details.Length, 100, ApprovalWriter.MaxDetails + 50);
        Assert.StartsWith("Get-Date;", ask.Details);
        Assert.EndsWith("Remove-Item a", ask.Details);
    }

    [Fact]
    public void A_message_for_a_chat_is_read_aloud_and_goes_to_the_chat_that_was_named()
    {
        var ask = Asked(Tool("chat_send"), new { chat = "rendering", text = "Procedi con la seconda" });
        Assert.Equal("Mando a Rendering: «Procedi con la seconda»?", ask.Question);
        Assert.Equal(Risk.Normal, ask.Risk);
        Assert.Equal(Rendering, ask.Input["chat"]!.GetValue<string>()); // whatever is on the phone's screen when the answer arrives
        Assert.Contains("Procedi con la seconda", ask.Details);
    }

    [Fact]
    public void A_long_message_is_summed_up_by_its_beginning()
    {
        var ask = Asked(Tool("chat_send"), new { chat = "Rendering", text = string.Join(' ', Enumerable.Repeat("parola", 200)) });
        Assert.StartsWith("Mando a Rendering un messaggio che comincia con «parola parola", ask.Question);
        Assert.EndsWith("»? Lo vedi tutto sullo schermo.", ask.Question);
        Assert.True(ask.Question.Length < 260);
    }

    [Fact]
    public void A_message_that_continues_in_a_copy_says_so()
    {
        _chats.Add("33333333-3333-3333-3333-333333333333", "Musica", reply: ["copy", "screen"]);
        Assert.Equal("Continuo Musica in una copia, scrivendo: «Vai»?", Asked(Tool("chat_send"), new { chat = "Musica", text = "Vai" }).Question);
    }

    [Fact]
    public void A_message_without_one_clear_chat_is_not_even_asked()
    {
        _chats.Add("33333333-3333-3333-3333-333333333333", "Rendering bagno", reply: ["note"]);
        _chats.Add("44444444-4444-4444-4444-444444444444", "Chiusa per sempre", reply: ["screen"]);

        var several = Assert.IsType<Refuse>(Write(Tool("chat_send"), new { chat = "render", text = "ok" }));
        Assert.Contains("Rendering bagno", several.Message);
        Assert.Contains("chiedi", several.Message, StringComparison.OrdinalIgnoreCase);
        Assert.IsType<Refuse>(Write(Tool("chat_send"), new { chat = "Fantasma", text = "ok" }));
        Assert.IsType<Refuse>(Write(Tool("chat_send"), new { chat = "Rendering", text = "  " }));
        Assert.IsType<Refuse>(Write(Tool("chat_send"), new { chat = "Chiusa per sempre", text = "ok" }));
    }

    [Fact]
    public void Agenda_questions_say_what_and_when()
    {
        var add = Asked(Tool("agenda_add"), new { title = "Dentista", start = "2026-12-23T15:00" });
        Assert.Equal("Metto in agenda Dentista, domani alle 15?", add.Question);
        Assert.Equal(Risk.Normal, add.Risk);
        Assert.Equal("2026-12-23T16:00", add.Input["end"]!.GetValue<string>());

        _memory.Remember(new AgendaEvent("e1", "Dentista", new DateTime(2026, 12, 23, 15, 0, 0), new DateTime(2026, 12, 23, 16, 0, 0)));
        var delete = Asked(Tool("agenda_delete"), new { id = "e1" });
        Assert.Equal("Cancello dall'agenda Dentista, domani alle 15?", delete.Question);
        Assert.Equal(Risk.High, delete.Risk);

        Assert.Equal("Sposto Dentista a dopodomani alle 9 e 30?", Asked(Tool("agenda_update"), new { id = "e1", start = "2026-12-24T09:30" }).Question);
        Assert.Equal("Cambio Dentista in agenda: si chiamerà Oculista?", Asked(Tool("agenda_update"), new { id = "e1", title = "Oculista" }).Question);
        Assert.Equal("Segno come fatto Dentista?", Asked(Tool("agenda_update"), new { id = "e1", done = true }).Question);
    }

    [Fact]
    public void Moving_an_event_keeps_its_length()
    {
        _memory.Remember(new AgendaEvent("e1", "Dentista", new DateTime(2026, 12, 23, 15, 0, 0), new DateTime(2026, 12, 23, 15, 30, 0)));
        Assert.Equal("2026-12-24T10:00", Asked(Tool("agenda_update"), new { id = "e1", start = "2026-12-24T09:30" }).Input["end"]!.GetValue<string>());
    }

    [Fact]
    public void Impossible_agenda_requests_go_back_to_claude()
    {
        Assert.IsType<Refuse>(Write(Tool("agenda_add"), new { title = "", start = "2026-12-23T15:00" }));
        Assert.IsType<Refuse>(Write(Tool("agenda_add"), new { title = "Dentista", start = "domani alle tre" }));
        Assert.IsType<Refuse>(Write(Tool("agenda_add"), new { title = "Dentista", start = "2026-12-23T15:00", end = "2026-12-23T14:00" }));
        Assert.Contains("agenda_list", Assert.IsType<Refuse>(Write(Tool("agenda_delete"), new { id = "boh" })).Message);
        Assert.IsType<Refuse>(Write(Tool("agenda_update"), new { id = "boh", title = "x" }));
    }

    [Fact]
    public void Alarm_questions_say_when_it_rings()
    {
        var add = Asked(Tool("alarm_add"), new { hour = 7, minute = 30, weekdays = new[] { 2, 3, 4, 5, 6 } });
        Assert.Equal("Metto la sveglia alle 7 e 30, dal lunedì al venerdì?", add.Question);
        Assert.Equal("Metto la sveglia alle 18?", Asked(Tool("alarm_add"), new { hour = 18, minute = 0 }).Question);

        _memory.Remember(new AlarmClock("a1", 7, 30, [2, 3], "Sveglia", true));
        Assert.Equal("Spengo la sveglia delle 7 e 30?", Asked(Tool("alarm_set_enabled"), new { id = "a1", enabled = false }).Question);
        Assert.Equal("Riaccendo la sveglia delle 7 e 30?", Asked(Tool("alarm_set_enabled"), new { id = "a1", enabled = true }).Question);
        var delete = Asked(Tool("alarm_delete"), new { id = "a1" });
        Assert.Equal("Cancello la sveglia delle 7 e 30?", delete.Question);
        Assert.Equal(Risk.High, delete.Risk);

        Assert.IsType<Refuse>(Write(Tool("alarm_add"), new { hour = 25, minute = 0 }));
        Assert.IsType<Refuse>(Write(Tool("alarm_add"), new { hour = 7, minute = 0, weekdays = new[] { 8 } }));
        Assert.Contains("alarms_list", Assert.IsType<Refuse>(Write(Tool("alarm_delete"), new { id = "boh" })).Message);
    }

    [Theory]
    [InlineData("left", 1, "Faccio clic su «pulsante Avvia»?")]
    [InlineData("right", 1, "Faccio clic destro su «pulsante Avvia»?")]
    [InlineData("left", 2, "Faccio doppio clic su «pulsante Avvia»?")]
    public void A_click_says_on_what(string button, int count, string expected)
    {
        var ask = Asked(Tool("click"), new { x = 10, y = 20, button, count, target = "pulsante Avvia" });
        Assert.Equal(expected, ask.Question);
        Assert.Equal(Risk.Normal, ask.Risk);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("pulsante Elimina")]
    [InlineData("Conferma ordine")]
    [InlineData("INVIA")]
    [InlineData("Delete all")]
    [InlineData("Paga ora")]
    [InlineData("la X per chiudere")]
    public void A_click_on_something_unknown_or_serious_needs_the_button(string? target)
    {
        var ask = Asked(Tool("click"), new { x = 10, y = 20, target });
        Assert.Equal(Risk.High, ask.Risk);
        Assert.EndsWith("?", ask.Question);
    }

    [Fact]
    public void Typing_reads_the_text_and_warns_about_enter()
    {
        var plain = Asked(Tool("type_text"), new { text = "ciao" });
        Assert.Equal(("Scrivo «ciao» dove c'è il cursore?", Risk.Normal), (plain.Question, plain.Risk));
        var enter = Asked(Tool("type_text"), new { text = "ciao\n" });
        Assert.Equal(("Scrivo «ciao» e premo Invio?", Risk.High), (enter.Question, enter.Risk));
    }

    [Theory]
    [InlineData("ctrl+c", "Premo Control C?", Risk.Normal)]
    [InlineData("escape", "Premo Esc?", Risk.Normal)]
    [InlineData("win+d", "Premo Windows D?", Risk.Normal)]
    [InlineData("alt+f4", "Premo Alt F4?", Risk.High)]
    [InlineData("enter", "Premo Invio?", Risk.High)]
    [InlineData("shift+delete", "Premo Maiuscole Canc?", Risk.High)]
    [InlineData("CTRL + W", "Premo Control W?", Risk.High)]
    public void Keys_have_italian_names(string combo, string question, Risk risk)
    {
        var ask = Asked(Tool("key"), new { combo });
        Assert.Equal((question, risk), (ask.Question, ask.Risk));
    }

    [Fact]
    public void Scrolling_is_low()
    {
        var ask = Asked(Tool("scroll"), new { x = 1, y = 1, amount = -5 });
        Assert.Equal(("Scorro la pagina verso il basso?", Risk.Low), (ask.Question, ask.Risk));
    }

    [Fact]
    public void A_new_file_is_normal_and_an_existing_one_is_an_overwrite()
    {
        var file = Path.Combine(_workspace, "note.txt");
        var fresh = Asked("Write", new { file_path = file, content = "ciao" });
        Assert.Equal(Risk.Normal, fresh.Risk);
        Assert.StartsWith("Creo il file note.txt nella cartella ynalab-approval", fresh.Question);
        Assert.Contains("ciao", fresh.Details);

        File.WriteAllText(file, "vecchio");
        var over = Asked("Write", new { file_path = file, content = "ciao" });
        Assert.Equal(Risk.High, over.Risk);
        Assert.Equal("Il file note.txt esiste già. Lo riscrivo da capo?", over.Question);
        Assert.Equal(Risk.High, Asked("Write", new { file_path = "note.txt", content = "ciao" }).Risk); // relative to the workspace

        var edit = Asked("Edit", new { file_path = file, old_string = "vecchio", new_string = "nuovo" });
        Assert.Equal(Risk.Normal, edit.Risk);
        Assert.StartsWith("Modifico il file note.txt nella cartella", edit.Question);
    }

    [Theory]
    [InlineData(@"C:\Users\nome\Desktop\note.txt", "Creo il file note.txt sul Desktop?")]
    [InlineData(@"C:\Users\nome\Documents\note.txt", "Creo il file note.txt nei Documenti?")]
    [InlineData(@"D:\note.txt", "Creo il file note.txt nel disco D?")]
    public void Folders_have_the_names_people_use(string path, string question) =>
        Assert.Equal(question, Asked("Write", new { file_path = path, content = "" }).Question);

    [Theory]
    [InlineData(@"C:\Windows\System32\drivers\etc\hosts")]
    [InlineData(@"C:\Users\nome\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\a.txt")]
    [InlineData(@"C:\Lavori\pulizia.bat")]
    [InlineData(@"\\server\cartella\note.txt")]
    public void Files_in_delicate_places_or_that_run_are_high(string path)
    {
        Assert.Equal(Risk.High, Asked("Write", new { file_path = path, content = "x" }).Risk);
        Assert.Equal(Risk.High, Asked("Edit", new { file_path = path, old_string = "a", new_string = "b" }).Risk);
    }

    [Fact]
    public void A_page_is_named_by_its_site()
    {
        var ask = Asked("WebFetch", new { url = "https://www.example.com/a/b?c=d", prompt = "riassumi" });
        Assert.Equal("Leggo una pagina del sito example.com?", ask.Question);
        Assert.Contains("https://www.example.com/a/b?c=d", ask.Details);
    }

    [Fact]
    public void An_unknown_tool_is_high()
    {
        var ask = Asked("Sconosciuto", new { a = 1 });
        Assert.Equal(("Posso usare uno strumento sul PC? Lo vedi sullo schermo.", Risk.High), (ask.Question, ask.Risk));
        Assert.Contains("Sconosciuto", ask.Details);
    }
}
