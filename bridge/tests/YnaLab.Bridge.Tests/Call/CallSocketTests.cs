using System.Text;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using YnaLab.Bridge.Call;
using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Config;

namespace YnaLab.Bridge.Tests.Call;

public class CallSocketTests : IAsyncDisposable
{
    private readonly CallApp _app = new();

    public ValueTask DisposeAsync() => _app.DisposeAsync();

    private static string? Str(JsonElement e, string name) => e.GetProperty(name).GetString();

    [Fact]
    public async Task A_whole_call()
    {
        await using var phone = await _app.DialAsync();
        var ready = await phone.NextAsync("ready");
        Assert.Equal(1, ready.GetProperty("seq").GetInt32());
        Assert.False(ready.GetProperty("resumed").GetBoolean());
        Assert.False(ready.GetProperty("running").GetBoolean());
        Assert.Equal(0, ready.GetProperty("approvals").GetArrayLength());

        var id = await phone.SayAsync("Come va il rendering?");
        Assert.Equal(id, Str(await phone.NextAsync("heard"), "id"));
        var claude = await _app.Claude.NextAsync();
        Assert.EndsWith("\nCome va il rendering?", (await claude.HearAsync()).Text);
        claude.Tool("mcp__ynalab__chats_list", "t1");
        var activity = await phone.NextAsync("activity");
        Assert.Equal(("chats", "Leggo le tue chat"), (Str(activity, "kind"), Str(activity, "text")));
        claude.Tool("mcp__ynalab__chat_read", "t2"); // the same words: not repeated
        claude.Say("Rendering ha **finito** tre versioni. Vuoi vederle?");
        claude.Done();

        var first = await phone.NextAsync("sentence");
        Assert.Equal(("s1", "Rendering ha finito tre versioni."), (Str(first, "id"), Str(first, "text")));
        Assert.Equal("Vuoi vederle?", await phone.SentenceAsync());
        var end = await phone.NextAsync("turn_end");
        Assert.Equal("done", Str(end, "outcome"));
        Assert.Null(Str(end, "error"));

        await phone.SayAsync("Sì");
        await phone.NextAsync("heard");
        Assert.EndsWith("\nSì", (await claude.HearAsync()).Text);
        await phone.SendAsync(new { type = "bye" });
        await claude.Gone;
        Assert.True(claude.Closed);
        await phone.ClosedAsync();
    }

    [Fact]
    public async Task The_first_sentence_leaves_before_the_second_is_finished()
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Ciao");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Delta("Ha finito tutto. Adesso as");
        Assert.Equal("Ha finito tutto.", await phone.SentenceAsync());
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task The_same_words_sent_twice_are_said_once()
    {
        var (phone, claude) = await _app.CallAsync();
        var id = await phone.SayAsync("Ciao");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        await phone.SendAsync(new { type = "say", id, text = "Ciao" });
        Assert.Equal(id, Str(await phone.NextAsync("heard"), "id"));
        claude.Say("Ciao.");
        claude.Done();
        Assert.Equal("Ciao.", await phone.SentenceAsync());
        Assert.Equal("done", Str(await phone.NextAsync("turn_end"), "outcome"));
        Assert.True(claude.NothingWritten);
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task Interrupting_is_immediate_and_nothing_more_comes_out()
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Raccontami una storia");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Delta("C'era una volta un re. Il");
        await phone.SentenceAsync();
        await phone.SendAsync(new { type = "interrupt" });
        // Claude has not even answered yet.
        Assert.Equal("interrupted", Str(await phone.NextAsync("turn_end"), "outcome"));
        var stop = await claude.InterruptedAsync();
        claude.Delta(" re aveva una figlia. E");
        claude.Ack(stop);
        claude.Aborted();

        await phone.SayAsync("Che ore sono?");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Say("Sono le dieci.");
        Assert.Equal("Sono le dieci.", await phone.SentenceAsync());
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task Speaking_during_a_turn_interrupts_it_with_its_question()
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Crea una cartella");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Ask("q1", "PowerShell", new { command = "mkdir prova", description = "Creo la cartella prova?" });
        var question = await phone.NextAsync("permission_request");

        var id = await phone.SayAsync("No, aspetta");
        var resolved = await phone.NextAsync("permission_resolved");
        Assert.Equal((Str(question, "id"), "cancelled"), (Str(resolved, "id"), Str(resolved, "outcome")));
        Assert.Equal("interrupted", Str(await phone.NextAsync("turn_end"), "outcome"));
        Assert.Equal(id, Str(await phone.NextAsync("heard"), "id"));
        var stop = await claude.InterruptedAsync();
        await phone.SendAsync(new { type = "permission_response", id = Str(question, "id"), allow = true }); // too late
        claude.Withdraw("q1");
        claude.Ack(stop);
        claude.Aborted();
        Assert.EndsWith("\nNo, aspetta", (await claude.HearAsync()).Text);
        Assert.True(claude.NothingWritten);
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task A_question_says_everything_and_yes_does_exactly_that()
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Chiudi Discord");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Ask("q1", "PowerShell", new { command = "Stop-Process -Name Discord", description = "Chiudo Discord?" });
        var q = await phone.NextAsync("permission_request");
        Assert.Equal("Chiudo Discord?", Str(q, "question"));
        Assert.Equal("Stop-Process -Name Discord", Str(q, "details"));
        Assert.Equal("high", Str(q, "risk"));
        Assert.Equal("s1", Str(q, "sentence"));
        Assert.Equal("2026-12-22T09:43:00Z", Str(q, "expiresAt"));
        await phone.SendAsync(new { type = "permission_response", id = Str(q, "id"), allow = true });
        Assert.Equal("allowed", Str(await phone.NextAsync("permission_resolved"), "outcome"));
        var answer = await claude.AnsweredAsync("q1");
        Assert.Equal("allow", Str(answer, "behavior"));
        Assert.Equal("Stop-Process -Name Discord", Str(answer.GetProperty("updatedInput"), "command"));

        claude.Ask("q2", "PowerShell", new { command = "Stop-Process -Name steam", description = "Chiudo Steam?" });
        q = await phone.NextAsync("permission_request");
        await phone.SendAsync(new { type = "permission_response", id = Str(q, "id"), allow = false });
        Assert.Equal("denied", Str(await phone.NextAsync("permission_resolved"), "outcome"));
        Assert.Equal("deny", Str(await claude.AnsweredAsync("q2"), "behavior"));
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task No_answer_in_two_minutes_means_no()
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Chiudi Discord");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Ask("q1", "PowerShell", new { command = "mkdir a", description = "Creo la cartella a?" });
        await phone.NextAsync("permission_request");
        _app.Time.Advance(TimeSpan.FromSeconds(120));
        Assert.Equal("expired", Str(await phone.NextAsync("permission_resolved"), "outcome"));
        Assert.Equal("deny", Str(await claude.AnsweredAsync("q1"), "behavior"));
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task What_makes_no_sense_goes_back_to_claude_without_disturbing_the_user()
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Digli di sì");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Ask("q1", "mcp__ynalab__chat_send", new { chat = "Fantasma", text = "sì" });
        var answer = await claude.AnsweredAsync("q1");
        Assert.Equal("deny", Str(answer, "behavior"));
        Assert.Contains("Fantasma", Str(answer, "message"));
        claude.Say("Non trovo quella chat.");
        Assert.Equal("Non trovo quella chat.", await phone.SentenceAsync());
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task After_a_drop_the_call_goes_on_exactly_where_it_was()
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Come va?");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Delta("Va tutto bene. R");
        Assert.Equal("Va tutto bene.", await phone.SentenceAsync());
        phone.Drop();

        claude.Delta("endering ha finito.");
        claude.Ask("q1", "PowerShell", new { command = "mkdir a", description = "Creo la cartella a?" });
        await _app.WroteAsync(claude, "permission_request");
        _app.Time.Advance(TimeSpan.FromSeconds(59));

        await using var again = await _app.DialAsync(callId: phone.CallId, lastSeq: phone.LastSeq);
        Assert.Equal("Rendering ha finito.", await again.SentenceAsync());
        var question = await again.NextAsync("permission_request");
        var ready = await again.NextAsync("ready");
        Assert.True(ready.GetProperty("resumed").GetBoolean());
        Assert.True(ready.GetProperty("running").GetBoolean());
        var pending = Assert.Single(ready.GetProperty("approvals").EnumerateArray());
        foreach (var field in new[] { "id", "sentence", "question", "details", "risk", "expiresAt" }) Assert.Equal(Str(question, field), Str(pending, field));

        _app.Time.Advance(TimeSpan.FromSeconds(30)); // the old timer is gone
        await again.SendAsync(new { type = "permission_response", id = Str(question, "id"), allow = true });
        Assert.Equal("allowed", Str(await again.NextAsync("permission_resolved"), "outcome"));
        await claude.AnsweredAsync("q1");
        claude.Say("Fatto.");
        claude.Done();
        Assert.Equal("Fatto.", await again.SentenceAsync());
        await again.NextAsync("turn_end");
        Assert.True(claude.NothingWritten);
    }

    [Fact]
    public async Task Sixty_seconds_after_a_drop_the_call_is_over()
    {
        var (phone, claude) = await _app.CallAsync();
        phone.Drop();
        await CallApp.WaitUntilAsync(() =>
        {
            _app.Time.Advance(TimeSpan.FromSeconds(60)); // again if the bridge had not noticed the drop yet
            return claude.Closed;
        });

        await using var again = await _app.DialAsync(callId: phone.CallId, lastSeq: phone.LastSeq);
        var ready = await again.NextAsync("ready"); // its number is higher than the ones the phone knows
        Assert.False(ready.GetProperty("resumed").GetBoolean());
        Assert.NotEqual(claude.Start.SessionId, (await _app.Claude.NextAsync()).Start.SessionId);
    }

    [Fact]
    public async Task The_same_phone_that_connects_again_replaces_itself_without_breaking_the_turn()
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Come va?");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        await using var again = await _app.DialAsync(callId: phone.CallId, lastSeq: phone.LastSeq);
        Assert.True((await again.NextAsync("ready")).GetProperty("running").GetBoolean());
        await phone.ClosedAsync();
        _app.Time.Advance(TimeSpan.FromSeconds(61));
        claude.Say("Tutto bene.");
        Assert.Equal("Tutto bene.", await again.SentenceAsync());
        Assert.True(claude.NothingWritten);
    }

    [Fact]
    public async Task Another_phone_has_its_own_call()
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Come va?");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        var (other, second) = await _app.CallAsync();
        await other.SayAsync("Ciao");
        await other.NextAsync("heard");
        await second.HearAsync();
        await other.SendAsync(new { type = "bye" });
        await second.Gone;
        claude.Say("Tutto bene.");
        Assert.Equal("Tutto bene.", await phone.SentenceAsync());
        await phone.DisposeAsync();
        await other.DisposeAsync();
    }

    [Fact]
    public async Task Every_error_has_a_kind_and_a_sentence()
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Ciao");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Failed("server_error", "connection_failed");
        var end = await phone.NextAsync("turn_end");
        Assert.Equal(("error", "network"), (Str(end, "outcome"), Str(end, "error")));
        Assert.Equal("Il PC non riesce a raggiungere Claude. Riprova tra un attimo.", Str(end, "text"));
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task Without_claude_the_phone_knows_why()
    {
        _app.Claude.Missing = true;
        await using var phone = await _app.DialAsync();
        await phone.NextAsync("ready");
        await phone.SayAsync("Ciao");
        await phone.NextAsync("heard");
        var end = await phone.NextAsync("turn_end");
        Assert.Equal(("missing", "Sul PC manca Claude Code."), (Str(end, "error"), Str(end, "text")));
    }

    [Fact]
    public async Task A_crash_is_said_and_the_answer_arrives_anyway()
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Come va?");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Exit();
        Assert.Equal("Un attimo, riparto.", await phone.SentenceAsync());
        var again = await _app.Claude.NextAsync();
        await again.HearAsync();
        again.Say("Tutto bene.");
        Assert.Equal("Tutto bene.", await phone.SentenceAsync());
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task With_a_voice_of_the_pc_every_sentence_is_followed_by_its_sound_in_order()
    {
        var (phone, claude) = await _app.CallAsync(voice: "F1");
        Assert.Equal(["F1"], _app.Speaker.Warmed);
        _app.Speaker.Hold();
        await phone.SayAsync("Come va?");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Say("Va tutto bene. Rendering ha finito.");
        claude.Ask("q1", "PowerShell", new { command = "mkdir a", description = "Creo la cartella a?" });
        Assert.Equal("Va tutto bene.", await phone.SentenceAsync()); // the words do not wait for the sound
        Assert.Equal("Rendering ha finito.", await phone.SentenceAsync());
        await phone.NextAsync("permission_request");
        _app.Speaker.Release();

        foreach (var (id, text) in new[] { ("s1", "Va tutto bene."), ("s2", "Rendering ha finito."), ("s3", "Creo la cartella a?") })
        {
            var audio = await phone.NextAsync("audio");
            Assert.Equal((id, 24_000), (Str(audio, "id"), audio.GetProperty("rate").GetInt32()));
            Assert.Equal(text, Encoding.UTF8.GetString(await phone.SamplesAsync()));
        }
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task When_the_voice_fails_the_phone_is_told_to_speak()
    {
        _app.Speaker.FailsOn = "Va tutto bene.";
        var (phone, claude) = await _app.CallAsync(voice: "F1");
        await phone.SayAsync("Come va?");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Delta("Va tutto bene. R");
        await phone.SentenceAsync();
        Assert.Equal("s1", Str(await phone.NextAsync("no_audio"), "id"));

        _app.Speaker.Hold(); // and when it is too slow
        claude.Delta("endering ha finito. E");
        await phone.SentenceAsync();
        await CallApp.WaitUntilAsync(() => { lock (_app.Speaker.Asked) return _app.Speaker.Asked.Count == 2; });
        _app.Time.Advance(TimeSpan.FromSeconds(10));
        Assert.Equal("s2", Str(await phone.NextAsync("no_audio"), "id"));
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task Interrupting_drops_the_sounds_that_were_not_sent()
    {
        var (phone, claude) = await _app.CallAsync(voice: "F1");
        _app.Speaker.Hold();
        await phone.SayAsync("Come va?");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Delta("Va tutto bene. R");
        await phone.SentenceAsync();
        await phone.SendAsync(new { type = "interrupt" });
        await phone.NextAsync("turn_end");
        _app.Speaker.Release();
        claude.Ack(await claude.InterruptedAsync());
        claude.Aborted();
        await phone.SayAsync("Allora?");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Delta("Eccomi di nuovo. D");
        await phone.SentenceAsync();
        Assert.Equal("s2", Str(await phone.NextAsync("audio"), "id"));
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task In_the_morning_claude_speaks_first()
    {
        _app.Chats.Add("a", "Rendering", ChatState.Done, null, 0, FakeChats.Message("user", "Rifai la cucina"), FakeChats.Message("claude", "Ecco tre versioni"));
        var (phone, claude) = await _app.CallAsync(mode: "briefing", context: new
        {
            now = "2026-12-22T07:30:00+01:00",
            agenda = new[] { new { id = "e1", title = "Dentista", start = "2026-12-22T15:00", end = "2026-12-22T15:30", priority = true, done = false } },
        });
        var (text, _) = await claude.HearAsync();
        Assert.Contains("Modo: mattino", text);
        Assert.Contains("Dentista", text);
        Assert.Contains("Ecco tre versioni", text);
        Assert.Equal(new DateTimeOffset(2026, 12, 21, 0, 0, 0, TimeSpan.FromHours(1)), _app.Chats.AskedBetween!.Value.From);
        Assert.Equal(new DateTimeOffset(2026, 12, 22, 0, 0, 0, TimeSpan.FromHours(1)), _app.Chats.AskedBetween!.Value.To);
        claude.Say("Buongiorno!");
        Assert.Equal("Buongiorno!", await phone.SentenceAsync());
        phone.Drop();

        await using var again = await _app.DialAsync(callId: phone.CallId, lastSeq: phone.LastSeq, mode: "briefing");
        await again.NextAsync("ready");
        Assert.True(claude.NothingWritten); // not from the beginning again
    }

    [Fact]
    public async Task A_first_message_that_is_not_a_hello_ends_the_connection_with_words()
    {
        await using var phone = await _app.DialAsync(hello: new { type = "hello", callId = "non-un-id" });
        Assert.False(string.IsNullOrEmpty(Str(await phone.NextAsync("ended"), "text")));
        await phone.ClosedAsync();
        Assert.Equal(0, _app.Claude.Count);
    }

    [Fact]
    public async Task Broken_or_unknown_messages_do_not_end_the_call()
    {
        var (phone, _) = await _app.CallAsync();
        await phone.Socket.Socket.SendAsync("{rotto"u8.ToArray(), System.Net.WebSockets.WebSocketMessageType.Text, true, default);
        await phone.SendAsync(new[] { 1 });
        await phone.SendAsync(new { type = "say", id = 7 });
        await phone.SendAsync(new { type = "qualcosa_di_nuovo" });
        await phone.SayAsync("Ciao", context: "non un oggetto");
        await phone.NextAsync("heard");
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task Claude_is_ready_before_the_call_and_another_one_after_it()
    {
        _app.App.Services.GetRequiredService<ConfigStore>().Update(c => c.CallModel = "fast");
        _app.Bus.PhoneArrives();
        var warm = await _app.Claude.NextAsync();
        Assert.Equal("fast", warm.Start.Model);
        await using var phone = await _app.DialAsync();
        await phone.NextAsync("ready");
        await phone.SayAsync("Ciao");
        await warm.HearAsync();
        Assert.Equal(1, _app.Claude.Count);
        await phone.SendAsync(new { type = "bye" });
        await warm.Gone;
        Assert.Equal("fast", (await _app.Claude.NextAsync()).Start.Model);
    }

    [Fact]
    public async Task The_model_chosen_for_a_call_is_kept_ready_from_then_on()
    {
        _app.Bus.PhoneArrives();
        var smart = await _app.Claude.NextAsync();
        Assert.Equal("smart", smart.Start.Model);
        await using var phone = await _app.DialAsync(hello: new { type = "hello", v = 2, callId = Guid.NewGuid(), mode = "pc", lastSeq = 0, model = "fast" });
        await phone.NextAsync("ready");
        Assert.Equal("fast", (await _app.Claude.NextAsync()).Start.Model);
        await smart.Gone;
        Assert.Equal("fast", _app.App.Services.GetRequiredService<ConfigStore>().Load().CallModel);
    }

    [Fact]
    public async Task A_claude_that_nobody_uses_is_closed_after_10_minutes()
    {
        _app.Bus.PhoneArrives();
        var warm = await _app.Claude.NextAsync();
        await warm.HandledAsync();
        _app.Time.Advance(TimeSpan.FromMinutes(10));
        Assert.False(warm.Closed); // the app is open: a call can come at any time
        _app.Bus.PhoneLeaves();
        _app.Time.Advance(TimeSpan.FromMinutes(10));
        await warm.Gone;
        Assert.True(warm.Closed);
        _app.Bus.PhoneArrives();
        await _app.Claude.NextAsync();
    }

    [Fact]
    public async Task When_the_bridge_stops_the_phone_knows_it_and_no_claude_is_left()
    {
        var (phone, claude) = await _app.CallAsync();
        _app.App.Services.GetRequiredService<IHostApplicationLifetime>().StopApplication();
        Assert.Contains("chiudendo", Str(await phone.NextAsync("ended"), "text"));
        await claude.Gone;
        Assert.True(claude.Closed);
        await phone.ClosedAsync();
    }
}
