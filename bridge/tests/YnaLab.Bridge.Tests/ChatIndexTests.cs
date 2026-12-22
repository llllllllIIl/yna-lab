using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Tests;

public sealed class ChatIndexTests : IDisposable
{
    private readonly TempFolder _folder = new();
    private readonly FakeTimeProvider _time = new(new DateTimeOffset(2026, 12, 22, 9, 0, 0, TimeSpan.Zero));

    public void Dispose() => _folder.Dispose();

    private string Projects => _folder["projects"];
    private string Saved => Path.Combine(_folder["data"], "chat-index");

    private ChatIndex NewIndex() =>
        new(new BridgeOptions { ClaudeProjectsDir = Projects, DataDir = _folder["data"] }, _time, NullLogger<ChatIndex>.Instance);

    private static IEnumerable<string?> Texts(ChatIndex index, ChatFile file) => index.Find(file.Id)!.Entries.Select(e => e.Text);

    [Fact]
    public async Task Only_what_was_added_is_read()
    {
        var file = new ChatFile(Projects);
        file.Human("uno");
        var index = NewIndex();
        await index.RefreshAsync();
        var first = index.Find(file.Id)!;
        var offset = first.Offset;
        Assert.Equal(file.Length, offset);

        // The old part is spoiled without changing the length or the end: whoever read it again would lose the message.
        using (var stream = new FileStream(file.Path, FileMode.Open, FileAccess.Write, FileShare.ReadWrite)) stream.Write("xxxx"u8);
        file.Claude("due");
        await index.RefreshAsync();

        Assert.Same(first, index.Find(file.Id));
        Assert.Equal(["uno", "due"], Texts(index, file));
        Assert.True(first.Entries[1].Offset >= offset);
    }

    [Fact]
    public async Task A_line_being_written_waits_for_its_end()
    {
        var file = new ChatFile(Projects);
        file.Human("uno");
        var whole = new ChatFile(_folder["altrove"]);
        whole.Claude("due è intero");
        var line = whole.ReadAll();
        var index = NewIndex();

        file.Raw(line[..60]);
        await index.RefreshAsync();
        Assert.Equal(["uno"], Texts(index, file));
        Assert.Equal(0, index.Find(file.Id)!.UnreadableLines);

        file.Raw(line[60..^1]);
        await index.RefreshAsync();
        Assert.Equal(["uno"], Texts(index, file));

        file.Raw("\n");
        await index.RefreshAsync();
        Assert.Equal(["uno", "due è intero"], Texts(index, file));
    }

    [Fact]
    public async Task A_file_cut_short_is_read_again_from_the_start()
    {
        var file = new ChatFile(Projects);
        file.Human("uno");
        var cut = file.Length;
        file.Tool("AskUserQuestion", new { questions = new[] { new { question = "Quale?" } } });
        var index = NewIndex();
        await index.RefreshAsync();
        Assert.NotNull(index.Find(file.Id)!.OpenQuestion);

        using (var stream = new FileStream(file.Path, FileMode.Open, FileAccess.Write)) stream.SetLength(cut);
        await index.RefreshAsync();

        Assert.Equal(["uno"], Texts(index, file));
        Assert.Null(index.Find(file.Id)!.OpenQuestion);
    }

    [Fact]
    public async Task A_file_replaced_by_a_longer_one_is_read_again_from_the_start()
    {
        var file = new ChatFile(Projects);
        file.Human("vecchio");
        var index = NewIndex();
        await index.RefreshAsync();
        var created = File.GetCreationTimeUtc(file.Path);

        var other = new ChatFile(_folder["altrove"]);
        other.Human("un messaggio nuovo e molto più lungo di quello che c'era prima");
        other.Claude("va bene");
        File.WriteAllText(file.Path, other.ReadAll());
        File.SetCreationTimeUtc(file.Path, created); // Windows gives the old date back to a file replaced at once

        await index.RefreshAsync();
        Assert.Equal(["un messaggio nuovo e molto più lungo di quello che c'era prima", "va bene"], Texts(index, file));
    }

    [Fact]
    public async Task After_a_restart_only_the_difference_is_read()
    {
        var file = new ChatFile(Projects);
        file.Human("uno");
        var index = NewIndex();
        await index.RefreshAsync();
        await index.SaveAsync();
        using (var stream = new FileStream(file.Path, FileMode.Open, FileAccess.Write, FileShare.ReadWrite)) stream.Write("xxxx"u8);
        file.Claude("due");

        var again = NewIndex();
        await again.RefreshAsync();

        Assert.Equal(["uno", "due"], Texts(again, file));
    }

    [Theory]
    [InlineData("")]
    [InlineData("non è json")]
    [InlineData("null")]
    [InlineData("{}")]
    [InlineData("""{"Version":0,"Transcript":null}""")]
    [InlineData("""{"Version":1,"Transcript":{"Id":"x"}}""")]
    public async Task A_damaged_saved_file_is_rebuilt(string damage)
    {
        var file = new ChatFile(Projects);
        file.Human("uno");
        Directory.CreateDirectory(Saved);
        File.WriteAllText(Path.Combine(Saved, file.Id + ".json"), damage);
        var index = NewIndex();
        await index.RefreshAsync();
        Assert.Equal(["uno"], Texts(index, file));
    }

    [Fact]
    public async Task The_index_is_saved_every_half_minute_and_forgets_deleted_chats()
    {
        var file = new ChatFile(Projects);
        file.Human("uno");
        var index = NewIndex();
        await index.RefreshAsync();
        var saved = Path.Combine(Saved, file.Id + ".json");
        var first = File.ReadAllText(saved);

        file.Claude("due");
        _time.Advance(TimeSpan.FromSeconds(29));
        await index.RefreshAsync();
        Assert.Equal(first, File.ReadAllText(saved));
        _time.Advance(TimeSpan.FromSeconds(1));
        await index.RefreshAsync();
        Assert.Contains("due", File.ReadAllText(saved));

        File.Delete(file.Path);
        await index.RefreshAsync();
        Assert.Null(index.Find(file.Id));
        Assert.False(File.Exists(saved));
    }

    [Fact]
    public async Task Lines_of_several_megabytes_and_unknown_records_do_no_harm()
    {
        var file = new ChatFile(Projects);
        file.Human("uno");
        file.Raw("{\"type\":\"mai-visto\",\"x\":\"" + new string('a', 3 << 20) + "\"}\n");
        file.Raw("spazzatura\n\n");
        file.Raw("{\"type\":\"user\",\"message\":{\"content\":[{\"type\":\"tool_result\",\"tool_use_id\":\"t\",\"content\":\"" + new string('b', 5 << 20) + "\"}]}}\r\n");
        file.Claude("due");
        var index = NewIndex();
        await index.RefreshAsync();
        var chat = index.Find(file.Id)!;
        Assert.Equal(["uno", "due"], Texts(index, file));
        Assert.Equal((1, 1), (chat.UnknownRecords, chat.UnreadableLines));
    }

    [Fact]
    public async Task Only_session_files_count()
    {
        var file = new ChatFile(Projects);
        file.Human("uno");
        var folder = Path.GetDirectoryName(file.Path)!;
        File.WriteAllText(Path.Combine(folder, "appunti.jsonl"), file.ReadAll());
        var agents = Directory.CreateDirectory(Path.Combine(folder, file.Id, "subagents")).FullName;
        File.WriteAllText(Path.Combine(agents, Guid.NewGuid() + ".jsonl"), file.ReadAll());
        var index = NewIndex();
        await index.RefreshAsync();
        Assert.Equal([file.Id], index.Chats.Select(c => c.Id));
    }

    [Fact]
    public async Task Without_the_folder_of_claude_there_are_no_chats()
    {
        var index = NewIndex();
        await index.RefreshAsync();
        Assert.True(index.IsComplete);
        Assert.Empty(index.Chats);
    }
}
