using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Tests;

/// <summary>What is remembered of a chat after its records were read.</summary>
public sealed class TranscriptTests : IDisposable
{
    private readonly TempFolder _folder = new();
    private readonly ChatFile _file;

    public TranscriptTests() => _file = new ChatFile(_folder.Path);

    public void Dispose() => _folder.Dispose();

    private Transcript Read()
    {
        var chat = new Transcript { Id = _file.Id, Path = _file.Path };
        using var handle = TranscriptFile.Open(_file.Path);
        TranscriptFile.ReadLines(handle, 0, (line, offset, _) => chat.Add(SessionLine.Parse(line, offset)));
        return chat;
    }

    [Fact]
    public void The_conversation_is_what_was_typed_and_what_claude_answered()
    {
        _file.Human("Rifai la cucina");
        _file.Tool("Bash", new { command = "x" }, "t1");
        _file.Queued("Con la luce della sera");
        _file.Result("t1");
        _file.Claude("Ecco la cucina.");
        _file.Note("Il bagno è pronto");

        Assert.Equal(["user", "user", "claude", "note"], Read().Entries.Select(e => e.Role));
        Assert.Equal(["Rifai la cucina", "Con la luce della sera", "Ecco la cucina.", "Il bagno è pronto"], Read().Entries.Select(e => e.Text));
    }

    [Fact]
    public void A_turn_goes_from_the_message_to_the_end_of_the_answer()
    {
        _file.Human("Rifai la cucina");
        Assert.True(Read().IsWorking);
        _file.After(10).Tool("Bash", id: "t1");
        _file.After(10).Queued("Con la luce della sera");
        _file.After(10).Result("t1");
        _file.After(10).Claude("Quasi fatto.", "tool_use");
        Assert.True(Read().IsWorking);
        _file.After(5).Claude("Ecco la cucina.");

        var chat = Read();

        Assert.False(chat.IsWorking);
        Assert.Equal(TurnOutcome.Done, chat.Turn!.End!.Outcome);
        Assert.Equal(new ChatWork(45, 1), chat.Entries[^1].Work);
        Assert.All(chat.Entries.SkipLast(1), e => Assert.Null(e.Work));
    }

    [Fact]
    public void Work_is_told_only_for_long_turns()
    {
        _file.Human("Ciao");
        _file.After(19).Claude("Ciao!");
        Assert.Null(Read().Entries[^1].Work);
    }

    [Fact]
    public void An_answer_written_in_two_records_ends_once_on_its_words()
    {
        _file.Human("Ciao");
        _file.After(30).Assistant([new JsonObject { ["type"] = "thinking", ["thinking"] = "…" }], "end_turn", "m1");
        _file.Assistant([ChatFile.TextBlock("Ciao!")], "end_turn", "m1");

        var chat = Read();

        Assert.False(chat.IsWorking);
        Assert.Equal(30, chat.Entries[^1].Work!.Seconds);
    }

    [Fact]
    public void Claude_can_go_on_after_its_answer()
    {
        _file.Human("Ciao");
        _file.After(30).Claude("Fatto.");
        _file.After(1).Tool("Bash");
        var chat = Read();
        Assert.True(chat.IsWorking);
        Assert.All(chat.Entries, e => Assert.Null(e.Work));
    }

    [Fact]
    public void Interruptions_and_errors_end_the_turn_in_their_own_way()
    {
        _file.Human("Ciao");
        _file.Tool("Bash");
        _file.Interrupted();
        Assert.Equal(TurnOutcome.Interrupted, Read().Turn!.End!.Outcome);

        _file.Human("Riprova");
        _file.Error("rate_limit");
        Assert.Equal((TurnOutcome.Failed, "rate_limit"), (Read().Turn!.End!.Outcome, Read().Turn!.End!.Error));
    }

    [Fact]
    public void An_open_question_disappears_with_its_answer()
    {
        _file.Human("Scegli");
        _file.Tool("AskUserQuestion", new { questions = new[] { new { question = "Quale?", options = new[] { new { label = "A" } } } } }, "q1");
        Assert.Equal("Quale?", Read().OpenQuestion!.Items.Single().Text);
        _file.Result("q1");
        Assert.Null(Read().OpenQuestion);
    }

    [Fact]
    public void Pictures_shown_go_with_the_next_words_of_claude()
    {
        File.WriteAllBytes(_folder["uno.png"], TestPicture.Png(64, 48));
        File.WriteAllBytes(_folder["due.jpg"], TestPicture.Jpeg(80, 60));
        _file.Human("Mostrami");
        _file.Tool("SendUserFile", new { files = new[] { _folder["uno.png"], _folder["due.jpg"], _folder["mai-nato.png"], _folder["video.mp4"] }, caption = "Le versioni" });

        var waiting = Read().WaitingEntry()!;
        Assert.Equal((2, ""), (waiting.Pictures.Count, waiting.Text));

        _file.Claude("Ecco le versioni.");
        var chat = Read();
        Assert.Null(chat.WaitingEntry());
        Assert.Equal([("1", 64, 48, "Le versioni"), ("2", 80, 60, "Le versioni")], chat.Entries[^1].Pictures.Select(p => (p.Id, p.Width, p.Height, p.Caption!)));
        Assert.Equal(["1", "2"], chat.Turn!.Shown.Select(p => p.Id));

        _file.Human("Un'altra");
        File.WriteAllBytes(_folder["tre.png"], TestPicture.Png());
        _file.Tool("SendUserFile", new { files = new[] { _folder["tre.png"] } });
        Assert.Equal("4", Read().Turn!.Shown.Single().Id); // the missing picture keeps its number
    }

    [Fact]
    public void Pictures_shown_without_a_word_become_a_message()
    {
        File.WriteAllBytes(_folder["uno.png"], TestPicture.Png());
        _file.Human("Mostrami");
        var id = _file.Tool("SendUserFile", new { files = new[] { _folder["uno.png"] } });
        _file.Interrupted();
        _file.Human("Grazie");
        var chat = Read();
        Assert.Equal(["Mostrami", "", "Grazie"], chat.Entries.Select(e => e.Text));
        Assert.Equal(id, chat.Entries[1].Id);
    }

    [Fact]
    public void Pictures_that_claude_looked_at_are_kept_apart_from_the_shown_ones()
    {
        _file.Human("Controlla");
        _file.Tool("mcp__pc__screenshot", id: "t1");
        _file.Result("t1", [.. Enumerable.Range(0, 8).Select(_ => TestPicture.Png())]);
        _file.Claude("Tutto a posto.");
        var chat = Read();
        Assert.Empty(chat.Turn!.Shown);
        Assert.Equal(["3", "4", "5", "6", "7", "8"], chat.Entries[^1].Pictures.Select(p => p.Id));
        Assert.All(chat.Entries[^1].Pictures, p => Assert.Equal(PictureOrigin.Seen, p.Origin));
    }

    [Theory]
    [InlineData(@"\\altro-pc\foto\a.png")]
    [InlineData("//altro-pc/foto/a.png")]
    [InlineData(@"\\?\UNC\altro-pc\foto\a.png")]
    [InlineData(@"\\.\C:\foto\a.png")]
    [InlineData(@"C:\foto\segreti.txt")]
    [InlineData("a.png:nascosto")]
    [InlineData("")]
    public void Paths_that_are_not_pictures_on_this_pc_are_never_opened(string path) =>
        Assert.Null(PictureFiles.Resolve(path, @"C:\Lavori"));

    [Fact]
    public void A_relative_path_starts_from_the_folder_of_the_chat() =>
        Assert.Equal(@"C:\Lavori\img\a.png", PictureFiles.Resolve(@"img\a.png", @"C:\Lavori"));

    [Fact]
    public void The_folder_is_the_one_the_chat_was_started_in()
    {
        _file.Human("Ciao");
        _file.Cwd = @"C:\Lavori\Rendering\sotto";
        _file.Claude("Ciao!");
        Assert.Equal(@"C:\Lavori\Rendering", Read().Folder);
    }

    [Fact]
    public void Old_and_long_texts_stay_in_the_file()
    {
        for (var i = 0; i < Transcript.TextsKept + 5; i++) _file.Claude($"messaggio {i}");
        _file.Claude(new string('x', Transcript.TextKept + 10));

        var chat = Read();

        Assert.Equal(6, chat.Entries.Count(e => e.Text is null));
        Assert.Null(chat.Entries[5].Text);
        Assert.Equal("messaggio 6", chat.Entries[6].Text);
        Assert.False(chat.Entries[^1].IsWhole);
        Assert.Equal(Transcript.TextKept, chat.Entries[^1].Text!.Length);
    }

    [Fact]
    public void It_survives_being_saved()
    {
        File.WriteAllBytes(_folder["uno.png"], TestPicture.Png());
        _file.Human("Scegli");
        _file.Claude("Vediamo.", "tool_use");
        _file.Tool("SendUserFile", new { files = new[] { _folder["uno.png"] } });
        _file.Tool("AskUserQuestion", new { questions = new[] { new { question = "Quale?", options = new[] { new { label = "A" } } } } }, "q1");
        var chat = Read();

        var json = JsonSerializer.Serialize(chat);
        var again = JsonSerializer.Deserialize<Transcript>(json)!;

        Assert.Equal(json, JsonSerializer.Serialize(again));
        Assert.Equal("Quale?", again.OpenQuestion!.Items.Single().Text);
        Assert.Single(again.WaitingEntry()!.Pictures);
        _file.Claude("Fatto.");
        again.Add(SessionLine.Parse(Encoding.UTF8.GetBytes(_file.ReadAll().TrimEnd('\n').Split('\n')[^1]), 99999));
        Assert.Single(again.Entries[^1].Pictures);
        Assert.False(again.IsWorking);
    }
}
