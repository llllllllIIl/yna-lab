using System.Net;
using System.Net.Http.Json;
using System.Text.Json;

namespace YnaLab.Bridge.Tests;

/// <summary>/sessions, as app 1.0 knows it.</summary>
public class HistoryTests
{
    private static readonly string Fixture = Path.Combine(AppContext.BaseDirectory, "Fixtures", "session-sample.jsonl");

    private static string Line(string role, string text, string ts = "2026-12-19T10:00:00Z") =>
        JsonSerializer.Serialize(new { type = role, message = new { role, content = text }, timestamp = ts, cwd = "C:\\x" });

    private static async Task<JsonElement> DetailOfAsync(params string[] lines)
    {
        using var app = new TestApp();
        var id = Guid.NewGuid().ToString();
        var folder = Directory.CreateDirectory(Path.Combine(app.Options.ClaudeProjectsDir, "C--x"));
        await File.WriteAllLinesAsync(Path.Combine(folder.FullName, id + ".jsonl"), lines);
        return await app.CreateAuthorizedClient().GetFromJsonAsync<JsonElement>($"/sessions/{id}");
    }

    private static IEnumerable<string?> Of(JsonElement detail, string property) =>
        detail.GetProperty("messages").EnumerateArray().Select(m => m.GetProperty(property).GetString());

    [Fact]
    public async Task Only_what_a_person_would_read_is_told()
    {
        var detail = await DetailOfAsync(await File.ReadAllLinesAsync(Fixture));

        Assert.Equal(["user", "assistant", "assistant"], Of(detail, "role"));
        Assert.Equal(["Spegni il PC tra 5 minuti", "Ok", "Fatto."], Of(detail, "text"));
        var summary = detail.GetProperty("summary");
        Assert.Equal(["id", "cwd", "title", "updatedAt", "messageCount"], summary.EnumerateObject().Select(p => p.Name));
        Assert.Equal("Spegni il PC tra 5 minuti", summary.GetProperty("title").GetString());
        Assert.Equal(@"C:\Users\Test\Progetto", summary.GetProperty("cwd").GetString());
        Assert.Equal(3, summary.GetProperty("messageCount").GetInt32());
        Assert.Equal(DateTimeOffset.Parse("2026-12-19T10:41:10Z"), summary.GetProperty("updatedAt").GetDateTimeOffset());
    }

    [Fact]
    public async Task What_was_typed_behind_the_context_of_the_app_or_during_the_work_is_told_too()
    {
        using var app = new TestApp();
        var chat = new ChatFile(app.Options.ClaudeProjectsDir);
        chat.Human("Rifai la cucina");
        chat.Tool("Bash");
        chat.Queued("Con la luce della sera");
        chat.Note("Un'altra chat ha finito");
        chat.Claude("Fatto");
        var detail = await app.CreateAuthorizedClient().GetFromJsonAsync<JsonElement>($"/sessions/{chat.Id}");
        Assert.Equal(["Rifai la cucina", "Con la luce della sera", "Fatto"], Of(detail, "text"));
    }

    [Fact]
    public async Task A_long_title_ends_with_dots()
    {
        var title = (await DetailOfAsync(Line("user", new string('a', 120)))).GetProperty("summary").GetProperty("title").GetString()!;
        Assert.Equal(new string('a', 80) + "…", title);
    }

    [Fact]
    public async Task The_title_given_by_the_user_wins_over_the_first_message()
    {
        var custom = JsonSerializer.Serialize(new { type = "custom-title", customTitle = "Spegnimento PC" });
        Assert.Equal("Spegnimento PC", (await DetailOfAsync(Line("user", "ciao"), custom)).GetProperty("summary").GetProperty("title").GetString());
    }

    [Fact]
    public async Task Times_that_are_not_times_do_no_harm()
    {
        var detail = await DetailOfAsync(
            """{"type":"user","message":{"role":"user","content":"ciao"},"timestamp":null}""",
            """{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"ok"}]},"timestamp":12345}""");
        Assert.Equal(["ciao", "ok"], Of(detail, "text"));
    }

    [Fact]
    public async Task A_session_without_words_is_not_listed()
    {
        using var app = new TestApp();
        new ChatFile(app.Options.ClaudeProjectsDir).Raw("{\"type\":\"summary\",\"summary\":\"x\"}\ngarbage\n");
        Assert.Empty((await app.CreateAuthorizedClient().GetFromJsonAsync<JsonElement[]>("/sessions"))!);
    }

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
