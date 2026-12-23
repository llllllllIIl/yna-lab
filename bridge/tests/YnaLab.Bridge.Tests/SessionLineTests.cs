using System.Text;
using System.Text.Json.Nodes;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Tests;

public sealed class SessionLineTests : IDisposable
{
    private readonly TempFolder _folder = new();
    private readonly ChatFile _file;

    public SessionLineTests() => _file = new ChatFile(_folder.Path);

    public void Dispose() => _folder.Dispose();

    private SessionRecord Last() => Parse(_file.ReadAll().TrimEnd('\n').Split('\n')[^1]);

    private static SessionRecord Parse(string line) => SessionLine.Parse(Encoding.UTF8.GetBytes(line), 0);

    [Fact]
    public void A_typed_message_is_kept_without_the_context_of_the_app()
    {
        var id = _file.Human("Rifai la cucina");

        var record = Last();

        Assert.Equal(RecordKind.Person, record.Kind);
        Assert.Equal("Rifai la cucina", record.Text);
        Assert.Equal(id, record.Id);
        Assert.Equal(_file.Now, record.At);
    }

    [Fact]
    public void A_message_typed_while_claude_works_is_kept_with_the_id_it_was_sent_with()
    {
        _file.Queued("Anche il bagno");
        var record = Last();
        Assert.Equal((RecordKind.Person, "Anche il bagno", true), (record.Kind, record.Text, record.Queued));

        var line = _file.ReadAll().Replace("\"commandMode\"", "\"source_uuid\":\"11111111-2222-3333-4444-555555555555\",\"commandMode\"");
        Assert.Equal("11111111-2222-3333-4444-555555555555", Parse(line.Trim()).Id);
    }

    [Fact]
    public void Pasted_text_is_kept_without_its_marks()
    {
        _file.Human("<pasted_content id=\"0a1b\">\nriga incollata\n</pasted_content id=\"0a1b\">\nche ne pensi?");
        Assert.Equal("riga incollata\n\nche ne pensi?", Last().Text);
    }

    [Fact]
    public void A_message_that_begins_with_a_tag_of_the_user_is_kept()
    {
        _file.Human("<div> cosa vuol dire?");
        Assert.Equal((RecordKind.Person, "<div> cosa vuol dire?"), (Last().Kind, Last().Text));
    }

    [Fact]
    public void A_message_from_another_chat_is_a_note_with_only_its_words()
    {
        _file.Note("La cucina è pronta", "m7");
        var record = Last();
        Assert.Equal((RecordKind.Note, "La cucina è pronta", "m7"), (record.Kind, record.Text, record.NoteId));
    }

    [Fact]
    public void What_the_program_writes_by_itself_is_not_the_user()
    {
        _file.TaskDone();
        Assert.Equal(RecordKind.Trigger, Last().Kind);

        _file.Record("user", "riassunto", r => { r["isCompactSummary"] = true; r["isVisibleInTranscriptOnly"] = true; });
        Assert.Equal(RecordKind.Nothing, Last().Kind);

        _file.Record("user", "istruzioni", r => r["isMeta"] = true);
        Assert.Equal(RecordKind.Nothing, Last().Kind);

        _file.Record("user", "sotto-agente", r => r["isSidechain"] = true);
        Assert.Equal(RecordKind.Nothing, Last().Kind);

        _file.Record("user", "<command-name>/clear</command-name>", _ => { });
        Assert.Equal(RecordKind.Nothing, Last().Kind);

        _file.Record("user", "Continua", r => r["turnOrigin"] = "host_synthetic");
        Assert.Equal(RecordKind.Trigger, Last().Kind);

        _file.Record("user", "rapporto", r =>
        {
            r["isMeta"] = true;
            r["origin"] = new JsonObject { ["kind"] = "peer", ["body"] = "rapporto", ["handback"] = true };
        });
        Assert.Equal(RecordKind.Trigger, Last().Kind);

        _file.Interrupted();
        Assert.Equal(RecordKind.Interrupted, Last().Kind);
    }

    [Fact]
    public void Talk_overheard_on_a_voice_call_is_not_a_message()
    {
        _file.Line(new JsonObject
        {
            ["type"] = "system",
            ["subtype"] = "voice_call_talk",
            ["content"] = "[TALK FROM A VOICE CALL - NOT USER INPUT]\nciao",
            ["isMeta"] = true,
            ["origin"] = new JsonObject { ["kind"] = "voice-call" },
        });
        Assert.Equal(RecordKind.Nothing, Last().Kind);
    }

    [Fact]
    public void A_record_nested_in_another_does_not_change_its_kind()
    {
        // The words {"type":"assistant","message":{ inside a tool result once made a user line pass for Claude's.
        _file.Record("user", new JsonArray(new JsonObject
        {
            ["type"] = "tool_result",
            ["tool_use_id"] = "t1",
            ["content"] = "{\"type\":\"assistant\",\"message\":{}}",
            ["nested"] = new JsonObject { ["type"] = "assistant", ["message"] = new JsonObject() },
        }), _ => { });
        Assert.Equal(RecordKind.ToolResults, Last().Kind);
        Assert.Equal(["t1"], Last().Results);
    }

    [Fact]
    public void Titles_unknown_records_and_broken_lines_are_told_apart()
    {
        Assert.Equal((RecordKind.CustomTitle, "Rendering"), (Parse("""{"type":"custom-title","customTitle":"Rendering"}""").Kind, Parse("""{"type":"custom-title","customTitle":"Rendering"}""").Text));
        Assert.Equal(RecordKind.AiTitle, Parse("""{"type":"ai-title","aiTitle":"Cucina"}""").Kind);
        Assert.Equal(RecordKind.Nothing, Parse("""{"type":"api-request-blob","message":{"content":"x"}}""").Kind);
        Assert.Equal(RecordKind.Unknown, Parse("""{"type":"novita","x":1}""").Kind);
        Assert.Equal(RecordKind.Unknown, Parse("""{"x":1,"type":"novita"}""").Kind);
        Assert.Equal(RecordKind.Unreadable, Parse("""{"type":"user","mess""").Kind);
        Assert.Equal(RecordKind.Unreadable, Parse("garbage").Kind);
        Assert.Equal(RecordKind.Nothing, Parse("[1,2]").Kind);
    }

    [Fact]
    public void Escapes_and_half_emoji_do_not_lose_the_message()
    {
        var record = Parse("""{"type":"user","message":{"content":"a\n\"b\" \u00e8 \ud83d\ude00 \ud83d fine"}}""");
        Assert.Equal("a\n\"b\" è 😀 \uFFFD fine", record.Text);
    }

    [Fact]
    public void An_error_of_the_service_becomes_a_sentence_for_the_user()
    {
        _file.Error("rate_limit", "You've hit your limit");
        var record = Last();
        Assert.Equal((RecordKind.Claude, "rate_limit"), (record.Kind, record.Error));
        Assert.Equal("Hai finito l'uso di Claude per ora. Riprova più tardi.", record.Text);
    }

    [Fact]
    public void What_the_program_writes_in_claudes_place_is_not_claude()
    {
        _file.Filler();
        Assert.Equal((RecordKind.Nothing, ""), (Last().Kind, Last().Text));
    }

    [Fact]
    public void Tools_become_plain_words_and_a_question_keeps_its_options()
    {
        Assert.Equal("Scrive il codice", Activity("Edit", new { file_path = @"C:\x\Program.cs" }));
        Assert.Equal("Scrive un documento", Activity("Write", new { file_path = @"C:\x\note.md" }));
        Assert.Equal("Guarda un'immagine", Activity("Read", new { file_path = @"C:\x\foto.PNG" }));
        Assert.Equal("Legge un file", Activity("Read", new { file_path = @"C:\x\dati.json" }));
        Assert.Equal("Esegue un comando", Activity("PowerShell", new { command = "Remove-Item x" }));
        Assert.Equal("Cerca sul web", Activity("WebSearch", new { query = "x" }));
        Assert.Equal("Usa il browser", Activity("mcp__Claude_Browser__navigate", new { url = "x" }));
        Assert.Equal("Usa un programma collegato", Activity("mcp__servizio__fai", new { }));
        Assert.Equal("Usa uno strumento", Activity("Novita", new { }));

        _file.Tool("AskUserQuestion", new
        {
            questions = new[]
            {
                new { header = "Versione", question = "Quale porto in 4K?", multiSelect = false, options = new object[] { new { label = "La prima", description = "Luce calda" }, new { label = "La seconda" } } },
            },
        }, "q1");
        var question = Last().Tools.Single().Question!;
        Assert.Equal("q1", question.Id);
        var item = question.Items.Single();
        Assert.Equal(("Versione", "Quale porto in 4K?", false), (item.Header, item.Text, item.Multi));
        Assert.Equal([new ChatOption("La prima", "Luce calda"), new ChatOption("La seconda", null)], item.Options);

        string Activity(string tool, object input)
        {
            _file.Tool(tool, input);
            return Last().Tools.Single().Activity;
        }
    }

    [Fact]
    public void A_picture_is_only_a_place_in_the_file()
    {
        var png = TestPicture.Png(64, 48);
        _file.Raw("{\"type\":\"summary\"}\n");
        var start = _file.Length;
        _file.Record("user", new JsonArray(ChatFile.ImageBlock(png), ChatFile.TextBlock("guarda")), r => r["origin"] = new JsonObject { ["kind"] = "human" });

        var bytes = File.ReadAllBytes(_file.Path);
        var record = SessionLine.Parse(bytes.AsSpan((int)start).TrimEnd((byte)'\n'), start);

        var picture = record.Pictures.Single();
        Assert.Equal(new PictureSize(64, 48), picture.Size);
        Assert.Equal(png, Convert.FromBase64String(Encoding.ASCII.GetString(bytes, (int)picture.Offset, picture.Length)));
        Assert.Equal("guarda", record.Text);
    }

    [Fact]
    public void Picture_sizes_are_read_from_the_header()
    {
        Assert.Equal(new PictureSize(40, 30), PictureSize.Of(TestPicture.Png()));
        Assert.Equal(new PictureSize(40, 30), PictureSize.Of(TestPicture.Jpeg()));
        Assert.Equal(new PictureSize(30, 40), PictureSize.Of(TestPicture.TurnedJpeg(40, 30, 6)));
        Assert.Equal(new PictureSize(40, 30), PictureSize.Of(TestPicture.TurnedJpeg(40, 30, 3)));
        Assert.False(PictureSize.Of("non è un'immagine"u8).IsKnown);
        Assert.False(PictureSize.Of(TestPicture.Png().AsSpan(0, 10)).IsKnown);
        // The smallest WebP headers of each kind: 550x368, lossy, lossless and extended.
        Assert.Equal(new PictureSize(550, 368), PictureSize.Of([.. "RIFF\0\0\0\0WEBPVP8 \0\0\0\0"u8, 0, 0, 0, 0x9D, 0x01, 0x2A, 0x26, 0x02, 0x70, 0x01, 0]));
        Assert.Equal(new PictureSize(550, 368), PictureSize.Of([.. "RIFF\0\0\0\0WEBPVP8L\0\0\0\0"u8, 0x2F, 0x25, 0xC2, 0x5B, 0x00, 0]));
        Assert.Equal(new PictureSize(550, 368), PictureSize.Of([.. "RIFF\0\0\0\0WEBPVP8X\0\0\0\0"u8, 0, 0, 0, 0, 0x25, 0x02, 0, 0x6F, 0x01, 0]));
    }
}
