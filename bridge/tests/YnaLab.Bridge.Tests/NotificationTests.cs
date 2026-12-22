using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Events;

namespace YnaLab.Bridge.Tests;

/// <summary>When a chat calls for attention, and when it must not.</summary>
public sealed class NotificationTests : IAsyncLifetime
{
    private readonly ChatLab _lab = new();

    /// <summary>The first look marks what is already there as seen: every test starts after it.</summary>
    public Task InitializeAsync() => _lab.LookAsync();

    public Task DisposeAsync()
    {
        _lab.Dispose();
        return Task.CompletedTask;
    }

    private async Task<JsonElement[]> ListAsync() => [.. (await _lab.GetJsonAsync("/notifications")).EnumerateArray()];

    private async Task<(string Kind, string Text)[]> ToldAsync() =>
        [.. (await ListAsync()).Select(n => (n.GetProperty("kind").GetString()!, n.GetProperty("text").GetString()!))];

    private async Task<bool> IsUnreadAsync(ChatFile file) =>
        (await _lab.GetJsonAsync($"/chats/{file.Id}/messages")).GetProperty("chat").GetProperty("unread").GetBoolean();

    private string Picture(string name)
    {
        var path = Path.Combine(_lab.App.Root, name);
        File.WriteAllBytes(path, TestPicture.Png(160, 100));
        return path;
    }

    /// <summary>A chat open on the PC, with a message of the user written now.</summary>
    private (ChatFile File, ChatLab.Session Session) Working(string cwd = @"C:\Lavori\Rendering")
    {
        var file = _lab.Chat(cwd);
        file.Raw("""{"type":"custom-title","customTitle":"Rendering"}""" + "\n");
        file.Human("Rifai la cucina");
        return (file, _lab.Open(file));
    }

    private void Finish(ChatFile file, ChatLab.Session session, string text, double after = 60)
    {
        _lab.Time.Advance(TimeSpan.FromSeconds(after));
        file.Now = _lab.Time.GetUtcNow();
        file.Claude(text);
        session.Is("idle");
    }

    [Fact]
    public async Task A_finished_turn_with_pictures_is_told_once_after_a_moment_of_quiet()
    {
        var (file, session) = Working();
        file.Tool("SendUserFile", new { files = new[] { Picture("1.png"), Picture("2.png"), Picture("3.png") }, caption = "Versioni" });
        await _lab.LookAsync();
        Finish(file, session, "Ecco tre versioni.");
        await _lab.LookAsync();
        await _lab.AfterAsync(2);
        Assert.Empty(await ListAsync());
        await _lab.AfterAsync(1);

        var only = Assert.Single(await ListAsync());
        Assert.Equal(["id", "kind", "chat", "text", "at", "images", "read"], only.EnumerateObject().Select(p => p.Name));
        Assert.Equal(("images", "Ha 3 immagini da mostrarti"), Assert.Single(await ToldAsync()));
        Assert.Equal($$"""{"id":"{{file.Id}}","title":"Rendering"}""", only.GetProperty("chat").GetRawText());
        Assert.Equal("""{"id":"1","width":160,"height":100,"caption":"Versioni"}""", only.GetProperty("images")[0].GetRawText());
        Assert.Equal("2026-12-22T09:01:00Z", only.GetProperty("at").GetString());
        Assert.False(only.GetProperty("read").GetBoolean());
        Assert.True(await IsUnreadAsync(file));

        await _lab.AfterAsync(10);
        session.Closes();
        await _lab.AfterAsync(60);
        Assert.Single(await ListAsync());
    }

    [Fact]
    public async Task A_pause_is_not_the_end()
    {
        var (file, session) = Working();
        Finish(file, session, "Ci siamo? Continuo.");
        await _lab.AfterAsync(2);
        session.Is("busy"); // something in the background made it go on
        await _lab.AfterAsync(5);
        Assert.Empty(await ListAsync());
    }

    [Theory]
    [InlineData("Ho finito.\n\nQuale porto in 4K?", "question", "Ti chiede: Quale porto in 4K?")]
    [InlineData("Va bene alle 19:30? Dimmi tu.", "question", "Ti chiede: Va bene alle 19:30?")]
    [InlineData("Che dici? Ho poi sistemato tutto", "question", "Ti chiede: Che dici?")]
    public async Task A_question_at_the_end_of_the_answer_is_told(string text, string kind, string told)
    {
        var (file, session) = Working();
        Finish(file, session, text, after: 5); // even after a short turn
        await _lab.AfterAsync(3);
        Assert.Equal((kind, told), Assert.Single(await ToldAsync()));
    }

    [Fact]
    public async Task A_question_far_from_the_end_does_not_count()
    {
        var (file, session) = Working();
        Finish(file, session, "Che dici? " + string.Concat(Enumerable.Repeat("Ho sistemato tutto. ", 12)));
        await _lab.AfterAsync(3);
        Assert.Empty(await ListAsync());
    }

    [Fact]
    public async Task A_plain_end_is_told_only_if_the_user_wants_it()
    {
        var (file, session) = Working();
        Finish(file, session, "La cucina è pronta. Ho cambiato la luce.");
        await _lab.AfterAsync(3);
        Assert.Empty(await ListAsync());
        Assert.True(await IsUnreadAsync(file)); // but the chat has something to read

        await _lab.Http.PostAsJsonAsync("/notifications/settings", new { done = true });
        file.Human("E il bagno?");
        session.Is("busy");
        await _lab.LookAsync();
        Assert.False(await IsUnreadAsync(file));
        Finish(file, session, "Il bagno è pronto. Ho cambiato anche quello.");
        await _lab.AfterAsync(3);
        Assert.Equal(("done", "Ha finito: Il bagno è pronto."), Assert.Single(await ToldAsync()));
    }

    [Fact]
    public async Task A_short_turn_without_questions_or_pictures_says_nothing()
    {
        await _lab.Http.PostAsJsonAsync("/notifications/settings", new { done = true });
        var (file, session) = Working();
        Finish(file, session, "Fatto.", after: 19);
        await _lab.AfterAsync(3);
        Assert.Empty(await ListAsync());
        Assert.False(await IsUnreadAsync(file));
    }

    [Fact]
    public async Task An_open_question_is_told_and_withdrawn_when_it_is_answered()
    {
        var (file, session) = Working();
        file.Tool("AskUserQuestion", new { questions = new[] { new { question = "Quale porto in 4K?", options = new[] { new { label = "A" } } } } }, "q1");
        session.Is("waiting", "input needed");
        await _lab.LookAsync();
        Assert.Equal(("question", "Ti chiede: Quale porto in 4K?"), Assert.Single(await ToldAsync()));
        await _lab.AfterAsync(5);
        Assert.Single(await ListAsync());

        file.Result("q1");
        session.Is("busy");
        await _lab.LookAsync();
        Assert.Empty(await ListAsync());
        Assert.False(await IsUnreadAsync(file));

        Finish(file, session, "Allora porto quella. Ti piace?");
        await _lab.AfterAsync(3);
        Assert.Equal(("question", "Ti chiede: Ti piace?"), Assert.Single(await ToldAsync()));
    }

    [Fact]
    public async Task An_approval_is_told_only_if_it_really_waits()
    {
        var (file, session) = Working();
        file.Tool("Bash", id: "t1");
        session.Is("waiting", "permission prompt");
        await _lab.AfterAsync(2);
        Assert.Empty(await ListAsync());
        await _lab.AfterAsync(1);
        Assert.Equal(("approval", "Aspetta il tuo permesso per andare avanti"), Assert.Single(await ToldAsync()));
        session.Is("busy");
        await _lab.LookAsync();
        Assert.Empty(await ListAsync());

        await _lab.AfterAsync(1);
        session.Is("waiting", "permission prompt");
        await _lab.AfterAsync(3);
        Assert.Single(await ListAsync()); // another one
    }

    [Fact]
    public async Task An_error_and_a_chat_that_dies_at_work_are_told_with_their_reason()
    {
        var (file, session) = Working();
        await _lab.AfterAsync(60, file);
        file.Error("rate_limit");
        session.Is("idle");
        await _lab.AfterAsync(3);
        Assert.Equal(("failed", "Hai finito l'uso di Claude per ora. Riprova più tardi."), Assert.Single(await ToldAsync()));

        file.Now = _lab.Time.GetUtcNow();
        file.Human("Riprova");
        session.Is("busy");
        await _lab.LookAsync();
        Assert.Empty(await ListAsync());
        session.Dies();
        await _lab.AfterAsync(9);
        Assert.Empty(await ListAsync());
        await _lab.AfterAsync(2);
        Assert.Equal(("failed", "Si è fermata prima di finire"), Assert.Single(await ToldAsync()));
        await _lab.AfterAsync(60);
        Assert.Single(await ListAsync());
    }

    [Fact]
    public async Task Stopped_by_the_user_or_silent_is_not_news()
    {
        var (file, session) = Working();
        await _lab.AfterAsync(60, file);
        file.Interrupted();
        session.Is("idle");
        await _lab.AfterAsync(3);

        file.Now = _lab.Time.GetUtcNow();
        file.TaskDone(); // Claude had nothing to say about it
        await _lab.AfterAsync(3);
        session.Closes();
        await _lab.AfterAsync(60);
        Assert.Empty(await ListAsync());
        Assert.False(await IsUnreadAsync(file));
    }

    [Fact]
    public async Task Who_is_already_looking_is_not_disturbed()
    {
        await using var phone = await WsClient.ConnectAsync(_lab.App, "/ws/events");
        await phone.ReceiveTypeAsync("hello");
        _lab.User.IsThere = true;
        var (file, session) = Working();
        Finish(file, session, "Quale preferisci?");
        await _lab.AfterAsync(3);
        var only = Assert.Single(await ListAsync());
        Assert.True(only.GetProperty("read").GetBoolean());
        Assert.False(await IsUnreadAsync(file));
        _lab.Get<IEventBus>().Publish(new { type = "fine" });
        while (await phone.ReceiveAsync() is var message && message.GetProperty("type").GetString() is var type && type != "fine")
            Assert.Equal("chat", type);
    }

    [Fact]
    public async Task Muted_chats_kinds_turned_off_and_calls_do_not_notify()
    {
        var (muted, one) = Working(@"C:\Lavori\Uno");
        await _lab.Http.PostAsJsonAsync("/notifications/settings", new { muted = new[] { muted.Id } });
        Finish(muted, one, "Quale?");

        var call = _lab.Chat(_lab.App.Options.WorkspaceDir);
        call.Human("dalla telefonata");
        Finish(call, _lab.Open(call), "Quale?");
        await _lab.AfterAsync(3);
        Assert.Empty(await ListAsync());

        await _lab.Http.PostAsJsonAsync("/notifications/settings", new { question = false, muted = Array.Empty<string>() });
        var (off, two) = Working(@"C:\Lavori\Due");
        Finish(off, two, "Quale?");
        await _lab.AfterAsync(3);
        Assert.Empty(await ListAsync());
    }

    [Fact]
    public async Task A_new_message_of_the_user_withdraws_what_was_still_to_read()
    {
        var (file, session) = Working();
        await using var phone = await WsClient.ConnectAsync(_lab.App, "/ws/events");
        Finish(file, session, "Quale preferisci?");
        await _lab.AfterAsync(3);
        var born = await phone.ReceiveTypeAsync("notification");
        Assert.Equal(1, born.GetProperty("unread").GetInt32());

        file.Human("La seconda");
        await _lab.LookAsync();
        var gone = await phone.ReceiveTypeAsync("notification_withdrawn");
        Assert.Equal(born.GetProperty("notification").GetProperty("id").GetString(), gone.GetProperty("id").GetString());
        Assert.Equal(0, gone.GetProperty("unread").GetInt32());
        Assert.Empty(await ListAsync());
    }

    [Fact]
    public async Task Reading_the_chat_or_the_notifications_is_told_to_every_phone()
    {
        var (one, first) = Working(@"C:\Lavori\Uno");
        var (two, second) = Working(@"C:\Lavori\Due");
        Finish(one, first, "Quale?");
        Finish(two, second, "Quale?");
        await _lab.AfterAsync(3);
        await using var phone = await WsClient.ConnectAsync(_lab.App, "/ws/events");
        Assert.Equal(2, (await phone.ReceiveTypeAsync("hello")).GetProperty("unread").GetInt32());

        Assert.Equal(HttpStatusCode.NoContent, (await _lab.Http.PostAsync($"/chats/{one.Id}/read", null)).StatusCode);
        var read = await phone.ReceiveTypeAsync("read");
        Assert.Equal((1, 1), (read.GetProperty("ids").GetArrayLength(), read.GetProperty("unread").GetInt32()));
        Assert.False(await IsUnreadAsync(one));
        await _lab.LookAsync();
        Assert.False((await phone.ReceiveTypeAsync("chat")).GetProperty("chat").GetProperty("unread").GetBoolean());

        Assert.Equal(HttpStatusCode.NoContent, (await _lab.Http.PostAsJsonAsync("/notifications/read", new { all = true })).StatusCode);
        Assert.Equal(0, (await phone.ReceiveTypeAsync("read")).GetProperty("unread").GetInt32());
        Assert.False(await IsUnreadAsync(two));
        Assert.All(await ListAsync(), n => Assert.True(n.GetProperty("read").GetBoolean()));

        one.Human("Grazie"); // what was already read stays in the list
        await _lab.LookAsync();
        Assert.Equal(2, (await ListAsync()).Length);

        Assert.Equal(HttpStatusCode.BadRequest, (await _lab.Http.PostAsJsonAsync("/notifications/read", new { })).StatusCode);
        Assert.Equal(HttpStatusCode.NotFound, (await _lab.Http.PostAsync($"/chats/{Guid.NewGuid()}/read", null)).StatusCode);
    }

    [Fact]
    public async Task Settings_are_kept_and_wrong_ones_refused()
    {
        Assert.Equal("""{"images":true,"question":true,"approval":true,"done":false,"failed":true,"muted":[]}""", (await _lab.GetJsonAsync("/notifications/settings")).GetRawText());
        var id = Guid.NewGuid().ToString();
        Assert.Equal(HttpStatusCode.NoContent, (await _lab.Http.PostAsJsonAsync("/notifications/settings", new { images = false, muted = new[] { id, id } })).StatusCode);
        Assert.Equal($$"""{"images":false,"question":true,"approval":true,"done":false,"failed":true,"muted":["{{id}}"]}""", (await _lab.GetJsonAsync("/notifications/settings")).GetRawText());
        Assert.Equal(HttpStatusCode.BadRequest, (await _lab.Http.PostAsJsonAsync("/notifications/settings", new { muted = new[] { "../x" } })).StatusCode);
    }

    [Fact]
    public async Task At_the_first_start_everything_is_already_seen_and_a_restart_forgets_nothing()
    {
        using var folder = new TempFolder();
        string first, second;
        using (var lab = new ChatLab(folder.Path))
        {
            var old = lab.Chat();
            old.Human("Ciao");
            old.After(60).Claude("Quale preferisci?");
            await lab.AfterAsync(100);
            Assert.Empty((await lab.GetJsonAsync("/notifications")).EnumerateArray());

            var young = lab.Chat(@"C:\Lavori\Nuova");
            young.Human("Ciao");
            young.After(60).Claude("Quale preferisci?");
            await lab.AfterAsync(100);
            first = Assert.Single((await lab.GetJsonAsync("/notifications")).EnumerateArray()).GetRawText();
        }
        using (var lab = new ChatLab(folder.Path))
        {
            lab.Time.Advance(TimeSpan.FromSeconds(200));
            var asleep = lab.Chat(@"C:\Lavori\Mentre");
            asleep.Human("Ciao");
            asleep.After(60).Claude("E questa?");
            await lab.AfterAsync(100);
            var list = (await lab.GetJsonAsync("/notifications")).EnumerateArray().ToList();
            Assert.Equal(2, list.Count);
            second = list[1].GetRawText();
        }
        Assert.Equal(first, second);
    }

    /// <summary>An antivirus or a backup can hold a file for a moment, right while the bridge starts.</summary>
    [Fact]
    public async Task A_chat_that_cannot_be_read_at_the_start_is_not_forgotten()
    {
        using var folder = new TempFolder();
        string id;
        using (var lab = new ChatLab(folder.Path))
        {
            await lab.LookAsync();
            var file = lab.Chat();
            id = file.Id;
            file.Human("Ciao");
            file.After(60).Claude("Quale preferisci?");
            await lab.AfterAsync(100);
            Assert.True(lab.Catalog.Find(id)!.Unread);
        }
        using (var lab = new ChatLab(folder.Path))
        {
            var bus = lab.Get<EventBus>();
            var start = bus.Join(new EventListener(), null).Seq;
            lab.Time.Advance(TimeSpan.FromSeconds(200));
            using (new FileStream(lab.Chat(id: id).Path, FileMode.Open, FileAccess.Read, FileShare.None)) await lab.LookAsync();
            Assert.Null(lab.Catalog.Find(id));
            await lab.AfterAsync(5);
            Assert.True(lab.Catalog.Find(id)!.Unread);
            var told = bus.Join(new EventListener(), start).Missed.Select(m => JsonDocument.Parse(m).RootElement.GetProperty("type").GetString());
            Assert.DoesNotContain(told, type => type!.StartsWith("notification", StringComparison.Ordinal));
        }
    }

    [Fact]
    public async Task What_is_still_to_read_is_not_forgotten_because_its_file_is_busy()
    {
        using var folder = new TempFolder();
        string id, saved;
        using (var lab = new ChatLab(folder.Path))
        {
            await lab.LookAsync();
            var file = lab.Chat();
            id = file.Id;
            file.Human("Ciao");
            file.After(60).Claude("Quale preferisci?");
            await lab.AfterAsync(100);
            saved = Path.Combine(lab.App.Options.DataDir, "notifications.json");
        }
        using (var lab = new ChatLab(folder.Path))
        {
            using (new FileStream(saved, FileMode.Open, FileAccess.Read, FileShare.None))
                await Assert.ThrowsAnyAsync<IOException>(lab.LookAsync);
            await lab.LookAsync();
            Assert.True(lab.Catalog.Find(id)!.Unread);
            Assert.Equal(1, (await lab.GetJsonAsync("/notifications")).GetArrayLength());
        }
    }

    /// <summary>A reply from the phone to an open chat arrives as a note, but it is the user who answered.</summary>
    [Fact]
    public async Task A_question_answered_from_the_phone_with_a_note_is_over()
    {
        var (file, session) = Working();
        Finish(file, session, "Quale preferisci?");
        await _lab.AfterAsync(5);
        Assert.Single(await ListAsync());
        file.Note("Ho finito la mia parte", "m1");
        await _lab.LookAsync();
        Assert.Single(await ListAsync()); // written by another Claude
        file.Note(OwnNote.Sign("La seconda"), "m2");
        await _lab.LookAsync();
        Assert.Empty(await ListAsync());
        Assert.Equal((false, "La seconda"), (_lab.Catalog.Find(file.Id)!.Unread, _lab.Catalog.Find(file.Id)!.LastUser));
    }

    /// <summary>Claude Code begins a copy of a chat with the same lines, the same ids included.</summary>
    [Fact]
    public async Task A_copy_made_on_the_pc_does_not_tell_the_old_answer_again()
    {
        var (file, session) = Working();
        Finish(file, session, "Quale preferisci?");
        await _lab.AfterAsync(5);
        Assert.Single(await ListAsync());

        var copy = _lab.Chat();
        copy.Raw(file.ReadAll());
        _lab.Open(copy, "idle");
        await _lab.AfterAsync(5);
        await _lab.AfterAsync(5);
        Assert.Single(await ListAsync());

        copy.Now = _lab.Time.GetUtcNow();
        copy.Human("La seconda");
        copy.After(60).Claude("Fatto. Ti piace?");
        await _lab.AfterAsync(70);
        Assert.Equal(copy.Id, (await ListAsync())[0].GetProperty("chat").GetProperty("id").GetString());
    }

    [Fact]
    public async Task A_settings_file_busy_for_a_moment_does_not_lose_a_notification()
    {
        var (file, session) = Working();
        Assert.Empty(await ListAsync());
        Finish(file, session, "Quale preferisci?");
        _lab.Time.Advance(TimeSpan.FromSeconds(5));
        using (new FileStream(_lab.App.Options.ConfigPath, FileMode.Open, FileAccess.Read, FileShare.None))
            await Record.ExceptionAsync(_lab.LookAsync); // it may fail, but not forget
        await _lab.LookAsync();
        Assert.Single(await ListAsync());
    }

    [Fact]
    public async Task Old_news_is_not_news()
    {
        var file = _lab.Chat();
        file.Now = ChatLab.Start.AddHours(-30);
        file.Human("Ciao");
        file.After(60).Claude("Quale preferisci?");
        await _lab.LookAsync();
        Assert.Empty(await ListAsync());
        Assert.False(await IsUnreadAsync(file));
    }

    [Fact]
    public async Task The_list_does_not_grow_forever()
    {
        var notifications = _lab.Get<Notifications>();
        for (var i = 0; i < 230; i++)
            notifications.Add(new Notification($"n{i}", "done", new NotificationChat("x", "X"), "Ha finito", _lab.Time.GetUtcNow(), [], false), null, null);
        var list = await _lab.GetJsonAsync("/notifications?limit=1000");
        Assert.Equal(200, list.GetArrayLength());
        Assert.Equal("n229", list[0].GetProperty("id").GetString());
        _lab.Time.Advance(TimeSpan.FromDays(15));
        notifications.Add(new Notification("nuova", "done", new NotificationChat("x", "X"), "Ha finito", _lab.Time.GetUtcNow(), [], false), null, null);
        Assert.Single((await _lab.GetJsonAsync("/notifications")).EnumerateArray());
    }

    [Theory]
    [InlineData(1, "Ha un'immagine da mostrarti")]
    [InlineData(2, "Ha 2 immagini da mostrarti")]
    public void One_and_many_are_said_properly(int count, string text) => Assert.Equal(text, NotificationTexts.Images(count));

    [Fact]
    public void Several_questions_together_are_counted()
    {
        ChatQuestionItem Item(string text) => new(null, text, false, []);
        Assert.Equal("Ha 2 domande per te", NotificationTexts.Question(new ChatQuestion("q", [Item("Una?"), Item("Due?")])));
        Assert.Equal("Aspetta una tua risposta", NotificationTexts.Question(null));
    }
}
