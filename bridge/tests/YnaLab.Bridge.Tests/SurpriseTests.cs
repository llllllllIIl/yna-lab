using System.Text;
using System.Text.Json.Nodes;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Tests;

/// <summary>The files of Claude Code are its own business and change without notice: one odd piece must never stop all the rest.</summary>
public sealed class SurpriseTests : IDisposable
{
    private readonly ChatLab _lab = new();

    public void Dispose() => _lab.Dispose();

    [Fact]
    public void Any_piece_of_any_line_can_become_something_else()
    {
        var file = _lab.Chat();
        file.Human("Ciao");
        file.Note("Una nota");
        file.Queued("In coda");
        file.Enqueue("In coda");
        file.Claude("Ecco.");
        file.Error("rate_limit");
        file.Tool("AskUserQuestion", new { questions = new[] { new { question = "Quale?", header = "Scelta", multiSelect = false, options = new[] { new { label = "Una", description = "La prima" } } } } });
        file.Tool("SendUserFile", new { files = new[] { @"C:\x\1.png" }, caption = "Una" }, id: "t");
        file.Result("t", TestPicture.Png());
        file.Raw("""{"type":"custom-title","customTitle":"Rendering"}""" + "\n");

        var tried = 0;
        foreach (var line in file.ReadAll().Split('\n', StringSplitOptions.RemoveEmptyEntries))
            foreach (var odd in Variants(line))
            {
                tried++;
                var chat = new Transcript { Id = file.Id, Path = file.Path };
                var problem = Record.Exception(() => chat.Add(SessionLine.Parse(Encoding.UTF8.GetBytes(odd), 0)));
                Assert.True(problem is null, $"{problem?.GetType().Name} {problem?.Message} on {odd}");
            }
        Assert.True(tried > 500, $"{tried}");
    }

    [Theory]
    [InlineData(new byte[] { 0xFF, 0xD8, 0xFF, 0xE1, 0, 8, 0x45, 0x78, 0x69, 0x66, 0, 0 })] // a photo cut inside its EXIF
    [InlineData(new byte[] { 0x42, 0x4D, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 9, 0, 0, 0, 0, 0, 0, 0x80 })] // an impossible height
    public async Task A_damaged_picture_does_not_hide_the_chats(byte[] picture)
    {
        var (damaged, other) = (_lab.Chat(), _lab.Chat());
        damaged.Result("t", picture);
        damaged.Human("Guarda");
        other.Human("Ciao");
        await _lab.LookAsync();
        Assert.Equal(2, _lab.Catalog.List().Count);
    }

    [Theory]
    [InlineData("\"pid\":", "\"pid\":\"12\",\"altro\":")]
    [InlineData("\"statusUpdatedAt\":", "\"statusUpdatedAt\":99999")]
    public async Task An_odd_file_of_an_open_chat_does_not_hide_the_others(string piece, string odd)
    {
        var (strange, normal) = (_lab.Chat(), _lab.Chat());
        strange.Human("Ciao");
        normal.Human("Ciao");
        var session = _lab.Open(strange);
        _lab.Open(normal);
        var path = Path.Combine(_lab.App.Options.ClaudeSessionsDir, $"{session.Pid}.json");
        File.WriteAllText(path, File.ReadAllText(path).Replace(piece, odd));
        await _lab.LookAsync();
        Assert.Equal(ChatState.Working, _lab.Catalog.Find(normal.Id)!.State);
    }

    /// <summary>The same line with one value changed into something of another kind, for every value and every kind.</summary>
    private static IEnumerable<string> Variants(string line)
    {
        string[] others = ["null", "5", "-1e400", "true", "\"\"", "\"\\ud83d\"", "\"<\"", "[]", "{}", "[null,5,\"x\",[[]],{\"type\":5}]", "{\"type\":\"text\"}"];
        var places = Places(JsonNode.Parse(line)!).Count();
        for (var i = 0; i < places; i++)
            foreach (var other in others)
            {
                var root = JsonNode.Parse(line)!;
                var place = Places(root).ElementAt(i);
                place.ReplaceWith(JsonNode.Parse("\"@@\""));
                yield return root.ToJsonString().Replace("\"@@\"", other);
            }
    }

    private static IEnumerable<JsonNode> Places(JsonNode node)
    {
        var inner = node switch
        {
            JsonObject o => o.Select(p => p.Value),
            JsonArray a => a.AsEnumerable(),
            _ => [],
        };
        foreach (var child in inner.OfType<JsonNode>())
        {
            yield return child;
            foreach (var deeper in Places(child)) yield return deeper;
        }
    }
}
