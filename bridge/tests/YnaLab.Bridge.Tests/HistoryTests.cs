using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using YnaLab.Bridge.History;

namespace YnaLab.Bridge.Tests;

public class HistoryTests
{
    private static readonly string Fixture = Path.Combine(AppContext.BaseDirectory, "Fixtures", "session-sample.jsonl");

    private static string Line(string role, string text, string ts = "2026-12-19T10:00:00Z") =>
        JsonSerializer.Serialize(new { type = role, message = new { role, content = text }, timestamp = ts, cwd = "C:\\x" });

    [Fact]
    public void Parses_only_human_readable_messages()
    {
        var d = SessionParser.Parse("abc", File.ReadLines(Fixture))!;

        Assert.Equal(["user", "assistant", "assistant"], d.Messages.Select(m => m.Role));
        Assert.Equal(["Spegni il PC tra 5 minuti", "Ok", "Fatto."], d.Messages.Select(m => m.Text));
        Assert.Equal("Spegni il PC tra 5 minuti", d.Summary.Title);
        Assert.Equal(@"C:\Users\Test\Progetto", d.Summary.Cwd);
        Assert.Equal(3, d.Summary.MessageCount);
        Assert.Equal(DateTimeOffset.Parse("2026-12-19T10:41:10Z"), d.Summary.UpdatedAt);
    }

    [Fact]
    public void Long_title_is_truncated_to_80_with_ellipsis()
    {
        var d = SessionParser.Parse("abc", [Line("user", new string('a', 120))])!;
        Assert.Equal(81, d.Summary.Title.Length);
        Assert.EndsWith("…", d.Summary.Title);
    }

    [Fact]
    public void Custom_title_wins_over_first_message()
    {
        var custom = JsonSerializer.Serialize(new { type = "custom-title", customTitle = "Spegnimento PC" });
        var d = SessionParser.Parse("abc", [Line("user", "ciao"), custom])!;
        Assert.Equal("Spegnimento PC", d.Summary.Title);
    }

    [Fact]
    public void Empty_session_returns_null() =>
        Assert.Null(SessionParser.Parse("abc", ["""{"type":"summary","summary":"x"}""", "garbage"]));

    private static async Task<(TestApp App, string Dir)> AppWithSessions()
    {
        var app = new TestApp();
        var dir = Path.Combine(app.Options.ClaudeProjectsDir, "C--x");
        Directory.CreateDirectory(dir);
        var older = Path.Combine(dir, "11111111-1111-1111-1111-111111111111.jsonl");
        var newer = Path.Combine(dir, "22222222-2222-2222-2222-222222222222.jsonl");
        await File.WriteAllLinesAsync(older, [Line("user", "vecchia")]);
        await File.WriteAllLinesAsync(newer, [Line("user", "nuova")]);
        File.SetLastWriteTimeUtc(older, DateTime.UtcNow.AddHours(-2));
        return (app, dir);
    }

    [Fact]
    public async Task Sessions_endpoint_lists_newest_first()
    {
        var (app, _) = await AppWithSessions();
        using var _app = app;
        var list = await app.CreateAuthorizedClient().GetFromJsonAsync<JsonElement[]>("/sessions");
        Assert.Equal(["nuova", "vecchia"], list!.Select(s => s.GetProperty("title").GetString()));
    }

    [Fact]
    public async Task Session_detail_returns_messages()
    {
        var (app, _) = await AppWithSessions();
        using var _app = app;
        var d = await app.CreateAuthorizedClient().GetFromJsonAsync<JsonElement>("/sessions/22222222-2222-2222-2222-222222222222");
        Assert.Equal("nuova", d.GetProperty("messages")[0].GetProperty("text").GetString());
    }

    [Fact]
    public async Task Unknown_or_invalid_id_is_404_or_400()
    {
        var (app, _) = await AppWithSessions();
        using var _app = app;
        var client = app.CreateAuthorizedClient();
        Assert.Equal(HttpStatusCode.NotFound, (await client.GetAsync("/sessions/33333333-3333-3333-3333-333333333333")).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await client.GetAsync("/sessions/..%5C..%5Cetc")).StatusCode);
    }

    [Fact]
    public async Task Missing_projects_folder_gives_empty_list()
    {
        using var app = new TestApp();
        var list = await app.CreateAuthorizedClient().GetFromJsonAsync<JsonElement[]>("/sessions");
        Assert.Empty(list!);
    }
}
