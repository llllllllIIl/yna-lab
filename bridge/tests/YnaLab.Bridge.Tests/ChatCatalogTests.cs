using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Tests;

/// <summary>GET /chats and /chats/{id}/messages, and what they say of the chats open on the PC.</summary>
public sealed class ChatCatalogTests : IDisposable
{
    private readonly ChatLab _lab = new();

    public void Dispose() => _lab.Dispose();

    private async Task<JsonElement> OnlyChatAsync()
    {
        await _lab.LookAsync();
        return Assert.Single((await _lab.GetJsonAsync("/chats")).EnumerateArray());
    }

    private static string[] Ids(JsonElement chats) => [.. chats.EnumerateArray().Select(c => c.GetProperty("id").GetString()!)];

    [Fact]
    public async Task A_closed_chat_is_told_with_its_last_words()
    {
        var file = _lab.Chat();
        file.Human("Rifai la **cucina**\ncon la luce della sera");
        file.After(60).Claude("Ecco tre versioni. Quale preferisci?");
        var chat = await OnlyChatAsync();

        Assert.Equal(
            ["id", "title", "project", "state", "activity", "since", "updatedAt", "lastUser", "lastClaude", "images", "thumbnails", "unread", "reply", "question"],
            chat.EnumerateObject().Select(p => p.Name));
        Assert.Equal(file.Id, chat.GetProperty("id").GetString());
        Assert.Equal("Rifai la cucina con la luce della sera", chat.GetProperty("title").GetString());
        Assert.Equal("Rendering", chat.GetProperty("project").GetString());
        Assert.Equal("closed", chat.GetProperty("state").GetString());
        Assert.Equal("2026-12-22T09:01:00Z", chat.GetProperty("updatedAt").GetString());
        Assert.Equal("Rifai la cucina con la luce della sera", chat.GetProperty("lastUser").GetString());
        Assert.Equal("Ecco tre versioni. Quale preferisci?", chat.GetProperty("lastClaude").GetString());
        Assert.Equal(["resume", "copy"], chat.GetProperty("reply").EnumerateArray().Select(r => r.GetString()!));
        Assert.Equal(JsonValueKind.Null, chat.GetProperty("activity").ValueKind);
    }

    [Fact]
    public async Task The_title_given_by_the_user_wins_then_claudes_then_the_first_words()
    {
        var file = _lab.Chat();
        file.Claude("Benvenuto.");
        Assert.Equal("Benvenuto.", (await OnlyChatAsync()).GetProperty("title").GetString());
        file.Human("Prima domanda");
        file.Human("Seconda domanda");
        Assert.Equal("Prima domanda", (await OnlyChatAsync()).GetProperty("title").GetString());
        file.Raw("""{"type":"ai-title","aiTitle":"Cucina di sera"}""" + "\n");
        Assert.Equal("Cucina di sera", (await OnlyChatAsync()).GetProperty("title").GetString());
        file.Raw("""{"type":"custom-title","customTitle":"Rendering"}""" + "\n" + """{"type":"ai-title","aiTitle":"Altro"}""" + "\n");
        Assert.Equal("Rendering", (await OnlyChatAsync()).GetProperty("title").GetString());
    }

    [Fact]
    public async Task While_claude_works_the_chat_says_on_what_in_plain_words()
    {
        var file = _lab.Chat();
        file.Human("Rifai la cucina");
        _lab.Open(file);
        Assert.Equal("Sta pensando", (await OnlyChatAsync()).GetProperty("activity").GetString());

        file.After(5).Tool("Bash", new { command = "render --segreto" }, "t1");
        var chat = await OnlyChatAsync();
        Assert.Equal("working", chat.GetProperty("state").GetString());
        Assert.Equal("Esegue un comando", chat.GetProperty("activity").GetString());
        Assert.Equal("2026-12-22T09:00:00Z", chat.GetProperty("since").GetString());
        Assert.DoesNotContain("segreto", chat.GetRawText());

        file.Result("t1");
        Assert.Equal("Sta pensando", (await OnlyChatAsync()).GetProperty("activity").GetString());
        Assert.Equal(["note", "copy", "screen"], (await OnlyChatAsync()).GetProperty("reply").EnumerateArray().Select(r => r.GetString()!));
    }

    [Fact]
    public async Task Idle_means_done_and_a_dead_process_means_closed()
    {
        var file = _lab.Chat();
        file.Human("Ciao");
        file.Claude("Ciao!");
        var session = _lab.Open(file, "idle");
        Assert.Equal("done", (await OnlyChatAsync()).GetProperty("state").GetString());

        session.Is("busy");
        Assert.Equal("working", (await OnlyChatAsync()).GetProperty("state").GetString());
        session.Dies(); // killed while busy: its file still says so
        Assert.Equal("closed", (await OnlyChatAsync()).GetProperty("state").GetString());
        _lab.Processes.Running[session.Pid] = 1; // Windows gave the same number to another program
        Assert.Equal("closed", (await OnlyChatAsync()).GetProperty("state").GetString());
    }

    [Fact]
    public async Task An_open_question_comes_with_its_options_and_can_only_be_answered_on_the_screen()
    {
        var file = _lab.Chat();
        file.Human("Scegli");
        file.After(10).Tool("AskUserQuestion", new
        {
            questions = new[] { new { header = "Versione", question = "Quale porto in 4K?", multiSelect = false, options = new object[] { new { label = "La prima", description = "Luce calda" }, new { label = "La seconda" } } } },
        }, "q1");
        _lab.Open(file, "waiting", waitingFor: "input needed");
        var chat = await OnlyChatAsync();

        Assert.Equal("asks", chat.GetProperty("state").GetString());
        Assert.Equal("2026-12-22T09:00:10Z", chat.GetProperty("since").GetString());
        Assert.Equal("""{"id":"q1","items":[{"header":"Versione","text":"Quale porto in 4K?","multi":false,"options":[{"label":"La prima","detail":"Luce calda"},{"label":"La seconda","detail":null}]}]}""",
            chat.GetProperty("question").GetRawText());
        Assert.Equal("screen", chat.GetProperty("reply")[0].GetString());
    }

    [Fact]
    public async Task Waiting_for_a_permission_is_a_state_of_its_own()
    {
        var file = _lab.Chat();
        file.Human("Pulisci");
        file.Tool("Bash");
        _lab.Open(file, "waiting", waitingFor: "permission prompt");
        var chat = await OnlyChatAsync();
        Assert.Equal("needs_approval", chat.GetProperty("state").GetString());
        Assert.Equal(["screen", "note", "copy"], chat.GetProperty("reply").EnumerateArray().Select(r => r.GetString()!));
    }

    [Fact]
    public async Task A_chat_in_a_terminal_has_no_window_to_open()
    {
        var file = _lab.Chat(entrypoint: "cli");
        file.Human("Ciao");
        _lab.Open(file, "idle", "cli");
        Assert.Equal(["note", "copy"], (await OnlyChatAsync()).GetProperty("reply").EnumerateArray().Select(r => r.GetString()!));
    }

    [Fact]
    public async Task Calls_helpers_and_empty_chats_are_not_in_the_list()
    {
        var call = _lab.Chat(@"C:\Lavori\Uno");
        call.Human("dalla telefonata");
        _lab.Get<IOwnSessions>().Add(call.Id);
        _lab.Chat(_lab.App.Options.WorkspaceDir).Human("nella cartella delle telefonate");
        _lab.Chat(@"C:\Lavori\Due", entrypoint: "sdk-cli").Human("da un programma");
        _lab.Chat(@"C:\Lavori\Tre").Raw("""{"type":"mode","mode":"normal"}""" + "\n");
        var mine = _lab.Chat();
        mine.Human("io");
        Assert.Equal(mine.Id, (await OnlyChatAsync()).GetProperty("id").GetString());
        Assert.Equal(HttpStatusCode.NotFound, (await _lab.Http.GetAsync($"/chats/{call.Id}/messages")).StatusCode);
    }

    [Theory]
    [InlineData(@"C:\Lavori\Sito\.claude\worktrees\nome-inventato", "Sito")]
    [InlineData(@"C:\Lavori\Sito\", "Sito")]
    [InlineData(@"C:\", @"C:\")]
    public async Task The_project_is_the_folder_a_person_would_name(string cwd, string project)
    {
        _lab.Chat(cwd).Human("Ciao");
        Assert.Equal(project, (await OnlyChatAsync()).GetProperty("project").GetString());
    }

    [Fact]
    public async Task Open_chats_come_first_and_pages_do_not_lose_chats_of_the_same_second()
    {
        List<ChatFile> files = [];
        for (var i = 0; i < 6; i++)
        {
            _lab.Time.Advance(TimeSpan.FromSeconds(i == 3 ? 0.2 : 60)); // the third and the fourth in the same second
            var file = _lab.Chat($@"C:\Lavori\P{i}");
            file.Human($"chat {i}");
            files.Add(file);
        }
        _lab.Open(files[0], "idle");
        await _lab.LookAsync();

        var first = await _lab.GetJsonAsync("/chats?limit=2");
        Assert.Equal([files[0].Id, files[5].Id], Ids(first));
        var second = await _lab.GetJsonAsync($"/chats?limit=2&before={first[1].GetProperty("updatedAt").GetString()}");
        Assert.Equal([files[4].Id, files[3].Id, files[2].Id], Ids(second));
        var third = await _lab.GetJsonAsync($"/chats?limit=2&before={second[2].GetProperty("updatedAt").GetString()}");
        Assert.Equal([files[1].Id], Ids(third));
        Assert.Empty(Ids(await _lab.GetJsonAsync($"/chats?limit=2&before={third[0].GetProperty("updatedAt").GetString()}")));
    }

    [Theory]
    [InlineData("PERCHE", true)]
    [InlineData("perché cucina", true)]
    [InlineData("cucina bagno", false)] // the two words are in different messages
    [InlineData("rendering", true)] // in the title
    [InlineData("%20", true)]
    [InlineData("niente", false)]
    public async Task Search_looks_at_titles_and_messages_without_minding_case_and_accents(string query, bool isFound)
    {
        var file = _lab.Chat();
        file.Raw("""{"type":"custom-title","customTitle":"Rendering"}""" + "\n");
        file.Human("Perché la cucina è scura?");
        file.Claude("Il bagno invece no.");
        await _lab.LookAsync();
        Assert.Equal(isFound ? 1 : 0, Ids(await _lab.GetJsonAsync($"/chats?query={query}")).Length);
    }

    [Fact]
    public async Task Search_reaches_the_old_messages_that_are_only_in_the_file()
    {
        var file = _lab.Chat();
        file.Human("la parola è zafferano");
        file.Claude(new string('a', Transcript.TextKept) + " e poi curcuma");
        for (var i = 0; i < Transcript.TextsKept + 5; i++) file.Claude($"riga {i}");
        await _lab.LookAsync();

        var hit = Assert.Single(_lab.Catalog.Search("Zafferano"));
        Assert.Equal((file.Id, "user", "la parola è zafferano"), (hit.ChatId, hit.Role, hit.Passage));
        Assert.EndsWith("e poi curcuma", Assert.Single(_lab.Catalog.Search("curcuma")).Passage);
        Assert.Single(Ids(await _lab.GetJsonAsync("/chats?query=zafferano")));
    }

    [Fact]
    public async Task Messages_come_in_pages_from_the_newest_each_oldest_first()
    {
        var file = _lab.Chat();
        List<string> ids = [];
        for (var i = 0; i < 5; i++) ids.Add(file.After(1).Human($"messaggio {i}"));
        await _lab.LookAsync();

        var last = await _lab.GetJsonAsync($"/chats/{file.Id}/messages?limit=2");
        Assert.Equal(["chat", "messages", "more"], last.EnumerateObject().Select(p => p.Name));
        Assert.Equal([ids[3], ids[4]], Ids(last.GetProperty("messages")));
        Assert.True(last.GetProperty("more").GetBoolean());
        var before = await _lab.GetJsonAsync($"/chats/{file.Id}/messages?limit=3&before={ids[3]}");
        Assert.Equal([ids[0], ids[1], ids[2]], Ids(before.GetProperty("messages")));
        Assert.False(before.GetProperty("more").GetBoolean());
        Assert.Equal("""{"id":"ID","role":"user","text":"messaggio 4","at":"2026-12-22T09:00:05Z","work":null,"images":[]}""".Replace("ID", ids[4]),
            last.GetProperty("messages")[1].GetRawText());
    }

    [Fact]
    public async Task Long_and_old_messages_arrive_whole()
    {
        var file = _lab.Chat();
        var text = string.Concat(Enumerable.Repeat("però sì 🙂 ", 1000)).Trim();
        var id = file.Claude(text);
        for (var i = 0; i < Transcript.TextsKept; i++) file.Claude($"riga {i}");
        await _lab.LookAsync();
        var page = await _lab.GetJsonAsync($"/chats/{file.Id}/messages?limit=200");
        page = await _lab.GetJsonAsync($"/chats/{file.Id}/messages?limit=200&before={page.GetProperty("messages")[0].GetProperty("id").GetString()}");
        Assert.Equal((id, text), (page.GetProperty("messages")[0].GetProperty("id").GetString(), page.GetProperty("messages")[0].GetProperty("text").GetString()));
    }

    [Fact]
    public async Task Wrong_requests_are_refused_and_strange_ones_put_within_limits()
    {
        var file = _lab.Chat();
        file.Human("Ciao");
        await _lab.LookAsync();
        async Task<HttpStatusCode> Status(string path) => (await _lab.Http.GetAsync(path)).StatusCode;

        Assert.Equal(HttpStatusCode.NotFound, await Status($"/chats/{Guid.NewGuid()}/messages"));
        Assert.Equal(HttpStatusCode.NotFound, await Status("/chats/..%5C..%5Csegreti/messages"));
        Assert.Equal(HttpStatusCode.NotFound, await Status($"/chats/{file.Id}/messages?before=mai-visto"));
        Assert.Equal(HttpStatusCode.BadRequest, await Status("/chats?before=ieri"));
        Assert.Equal(HttpStatusCode.BadRequest, await Status("/chats?limit=tanti"));
        Assert.Equal(HttpStatusCode.OK, await Status("/chats?limit=-5&query=" + new string('x', 5000)));
        Assert.Single((await _lab.GetJsonAsync($"/chats/{file.Id}/messages?limit=0")).GetProperty("messages").EnumerateArray());
        Assert.Equal(HttpStatusCode.Unauthorized, (await _lab.App.CreateClient().GetAsync("/chats")).StatusCode);
    }

    [Fact]
    public async Task What_was_said_between_two_moments_is_chosen_by_the_date_of_the_messages()
    {
        var old = _lab.Chat(@"C:\Lavori\Uno");
        old.Now = ChatLab.Start.AddDays(-1);
        old.Human("ieri");
        old.Now = ChatLab.Start;
        old.Human("oggi");
        _lab.Chat(@"C:\Lavori\Due").Human("solo oggi");
        await _lab.LookAsync();
        var page = Assert.Single(_lab.Catalog.Between(ChatLab.Start.AddDays(-2), ChatLab.Start.AddHours(-1)));
        Assert.Equal(["ieri"], page.Messages.Select(m => m.Text));
    }

    // ---- pictures

    private async Task<(ChatFile File, string Path)> ShownAsync(byte[] picture, string name)
    {
        var path = Path.Combine(_lab.App.Root, name);
        File.WriteAllBytes(path, picture);
        var file = _lab.Chat();
        file.Human("Mostrami");
        file.Tool("SendUserFile", new { files = new[] { path }, caption = "Versione 1" });
        file.After(30).Claude("Eccola.");
        await _lab.LookAsync();
        return (file, path);
    }

    private static async Task<System.Drawing.Size> SizeAsync(HttpResponseMessage response)
    {
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal("image/jpeg", response.Content.Headers.ContentType!.MediaType);
        using var image = System.Drawing.Image.FromStream(await response.Content.ReadAsStreamAsync());
        return image.Size;
    }

    [Fact]
    public async Task Pictures_shown_are_in_the_message_and_on_the_chat()
    {
        var (file, _) = await ShownAsync(TestPicture.Png(1600, 1000), "uno.png");
        var chat = await OnlyChatAsync();
        Assert.Equal(1, chat.GetProperty("images").GetInt32());
        Assert.Equal("1", chat.GetProperty("thumbnails")[0].GetString());
        var message = (await _lab.GetJsonAsync($"/chats/{file.Id}/messages")).GetProperty("messages")[1];
        Assert.Equal("""[{"id":"1","width":1600,"height":1000,"caption":"Versione 1"}]""", message.GetProperty("images").GetRawText());
        Assert.Equal("""{"seconds":30,"tools":1}""", message.GetProperty("work").GetRawText());
    }

    [Theory]
    [InlineData("?w=800", 800, 500)]
    [InlineData("", 1600, 1000)]
    [InlineData("?w=9999", 1600, 1000)] // never larger than it is
    [InlineData("?w=1", 32, 20)]
    public async Task Pictures_are_scaled_on_request(string query, int width, int height)
    {
        var (file, _) = await ShownAsync(TestPicture.Png(1600, 1000), "uno.png");
        Assert.Equal(new System.Drawing.Size(width, height), await SizeAsync(await _lab.Http.GetAsync($"/chats/{file.Id}/images/1{query}")));
    }

    [Theory]
    [InlineData((ushort)6, "?w=60", 60, 80)]
    [InlineData((ushort)6, "", 300, 400)]
    [InlineData((ushort)3, "", 400, 300)]
    public async Task A_photo_taken_with_a_turned_phone_is_straight(ushort orientation, string query, int width, int height)
    {
        var (file, _) = await ShownAsync(TestPicture.TurnedJpeg(400, 300, orientation), "foto.jpg");
        var response = await _lab.Http.GetAsync($"/chats/{file.Id}/images/1{query}");
        Assert.Equal(new System.Drawing.Size(width, height), await SizeAsync(response));
        // The gold corner is at the top left of the file: turned by a quarter it goes to the top right, by half to the bottom right.
        using var image = new System.Drawing.Bitmap(new MemoryStream(await response.Content.ReadAsByteArrayAsync()));
        var corner = orientation == 6 ? image.GetPixel(width - 5, 5) : image.GetPixel(width - 5, height - 5);
        Assert.True(corner.R > 200 && corner.B < 90, $"{corner}");
    }

    [Fact]
    public async Task A_picture_inside_the_chat_file_is_served_too()
    {
        var file = _lab.Chat();
        file.Record("user", new System.Text.Json.Nodes.JsonArray(ChatFile.TextBlock("Guarda"), ChatFile.ImageBlock(TestPicture.Png(64, 48))), r => r["origin"] = new System.Text.Json.Nodes.JsonObject { ["kind"] = "human" });
        await _lab.LookAsync();
        Assert.Equal(new System.Drawing.Size(64, 48), await SizeAsync(await _lab.Http.GetAsync($"/chats/{file.Id}/images/1")));
    }

    [Fact]
    public async Task A_picture_already_received_is_not_sent_again_until_it_changes()
    {
        var (file, path) = await ShownAsync(TestPicture.Png(), "uno.png");
        var url = $"/chats/{file.Id}/images/1?w=20";
        var tag = (await _lab.Http.GetAsync(url)).Headers.ETag!;

        async Task<HttpResponseMessage> AskAgainAsync()
        {
            var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.IfNoneMatch.Add(new EntityTagHeaderValue(tag.Tag));
            return await _lab.Http.SendAsync(request);
        }

        var same = await AskAgainAsync();
        Assert.Equal((HttpStatusCode.NotModified, 0), (same.StatusCode, (await same.Content.ReadAsByteArrayAsync()).Length));
        File.WriteAllBytes(path, TestPicture.Png(50, 50));
        Assert.Equal(HttpStatusCode.OK, (await AskAgainAsync()).StatusCode);
        File.Delete(path);
        Assert.Equal(HttpStatusCode.NotFound, (await AskAgainAsync()).StatusCode);
    }

    [Fact]
    public async Task A_file_that_only_pretends_to_be_a_picture_is_not_served()
    {
        var (file, path) = await ShownAsync(TestPicture.Png(), "uno.png");
        File.WriteAllText(path, "una lista di segreti");
        Assert.Equal(HttpStatusCode.NotFound, (await _lab.Http.GetAsync($"/chats/{file.Id}/images/1")).StatusCode);
        Assert.Equal(HttpStatusCode.NotFound, (await _lab.Http.GetAsync($"/chats/{file.Id}/images/2")).StatusCode);
        Assert.Equal(HttpStatusCode.NotFound, (await _lab.Http.GetAsync($"/chats/{file.Id}/images/..%5Cuno.png")).StatusCode);
    }

    [Fact]
    public void The_picture_cache_forgets_the_oldest_when_it_is_full()
    {
        var cache = new ByteCache(100);
        cache.Put("a", new byte[40]);
        cache.Put("b", new byte[40]);
        Assert.NotNull(cache.Get("a"));
        cache.Put("c", new byte[40]);
        cache.Put("enorme", new byte[101]);
        Assert.Null(cache.Get("b"));
        Assert.NotNull(cache.Get("a"));
        Assert.Null(cache.Get("enorme"));
        Assert.Equal(80, cache.Size);
    }

    // ---- open on the PC

    [Fact]
    public async Task Opening_a_chat_uses_the_id_that_the_claude_app_gave_it()
    {
        var file = _lab.Chat();
        file.Human("Ciao");
        await _lab.LookAsync();
        async Task<HttpStatusCode> OpenAsync(string id) => (await _lab.Http.PostAsync($"/chats/{id}/open", null)).StatusCode;

        Assert.Equal(HttpStatusCode.Conflict, await OpenAsync(file.Id));
        var terminal = _lab.Open(file, "idle", "cli");
        Assert.Equal(HttpStatusCode.Conflict, await OpenAsync(file.Id));
        terminal.Closes();
        _lab.Open(file, "idle");
        Assert.Equal(HttpStatusCode.NoContent, await OpenAsync(file.Id));
        Assert.Equal([ChatLab.Session.DesktopId], _lab.Opener.Opened);
        Assert.Equal(HttpStatusCode.NotFound, await OpenAsync(Guid.NewGuid().ToString()));
    }

    [Theory]
    [InlineData("local_0a1b2c3d-0000-4000-8000-000000000001", true)]
    [InlineData("local_1&altro=x", false)]
    [InlineData("last", false)]
    [InlineData(null, false)]
    public void Only_an_id_of_the_right_form_ends_in_a_link(string? hostId, bool isGood) =>
        Assert.Equal(isGood ? hostId : null, new LiveSession(1, "x", "idle", null, null, "claude-desktop", hostId, null).DesktopId);
}
