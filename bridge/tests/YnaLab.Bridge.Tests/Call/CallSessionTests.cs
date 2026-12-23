using System.Collections.Concurrent;
using System.Text.Json.Nodes;
using System.Threading.Channels;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Call;
using YnaLab.Bridge.Chat;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Tests.Call;

public class CallSessionTests : IAsyncDisposable
{
    private readonly ScriptedClaude _claude = new();
    private readonly FakeTimeProvider _time = new(new DateTimeOffset(2026, 12, 22, 9, 41, 0, TimeSpan.Zero));
    private readonly OwnIds _own = new();
    private readonly Channel<CallEvent> _events = Channel.CreateUnbounded<CallEvent>();
    private readonly CallSession _session;

    private sealed class OwnIds : IOwnSessions
    {
        public readonly ConcurrentBag<string> Ids = [];
        public void Add(string sessionId) => Ids.Add(sessionId);
        public bool Contains(string sessionId) => Ids.Contains(sessionId);
    }

    public CallSessionTests()
    {
        _session = new CallSession(_claude, _own, _time, "smart", NullLogger.Instance) { Sink = e => _events.Writer.TryWrite(e) };
    }

    public ValueTask DisposeAsync() => _session.DisposeAsync();

    private async Task<T> Next<T>() where T : CallEvent
    {
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        return Assert.IsType<T>(await _events.Reader.ReadAsync(limit.Token));
    }

    private async Task<string> TextOf(int turn)
    {
        var text = "";
        while (true)
        {
            using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            var e = await _events.Reader.ReadAsync(limit.Token);
            Assert.Equal(turn, e.Turn);
            if (e is TextPiece piece) text += piece.Text;
            else if (e is TextEnded) return text;
        }
    }

    private async Task<ScriptedProcess> Warm()
    {
        _session.Warm();
        var claude = await _claude.NextAsync();
        await _session.Warmed.WaitAsync(TimeSpan.FromSeconds(10));
        return claude;
    }

    [Fact]
    public async Task Two_turns_with_the_same_process()
    {
        var claude = await Warm();
        Assert.False(claude.Start.Resume);
        Assert.True(_own.Contains(claude.Start.SessionId));
        Assert.Equal("smart", claude.Start.Model);

        var first = _session.Say("Ciao");
        Assert.Equal("Ciao", (await claude.HearAsync()).Text);
        claude.Init();
        claude.Say("Ciao, dimmi pure.");
        claude.Done("Ciao, dimmi pure.");
        Assert.Equal("Ciao, dimmi pure.", await TextOf(first));
        Assert.Null((await Next<TurnEnded>()).Failure);

        var second = _session.Say("Che ore sono?");
        Assert.NotEqual(first, second);
        Assert.Equal("Che ore sono?", (await claude.HearAsync()).Text);
        claude.Say("Sono le dieci.");
        claude.Done();
        Assert.Equal("Sono le dieci.", await TextOf(second));
        Assert.Equal(second, (await Next<TurnEnded>()).Turn);
        Assert.Equal(1, _claude.Count);
    }

    [Fact]
    public async Task What_is_said_while_it_starts_waits_for_it()
    {
        _claude.AutoReady = false;
        _session.Say("Ciao");
        var claude = await _claude.NextAsync();
        Assert.Equal("initialize", (await claude.ReadAsync()).GetProperty("request").GetProperty("subtype").GetString());
        Assert.True(claude.NothingWritten);
        claude.Ready();
        Assert.Equal("Ciao", (await claude.HearAsync()).Text);
    }

    [Fact]
    public async Task An_answer_without_streamed_text_is_spoken_too()
    {
        var claude = await Warm();
        var turn = _session.Say("Ciao");
        await claude.HearAsync();
        claude.Done("Eccomi.");
        Assert.Equal("Eccomi.", await TextOf(turn));
        await Next<TurnEnded>();
    }

    [Fact]
    public async Task Interrupting_stops_the_turn_and_the_next_one_starts_when_claude_is_free()
    {
        var claude = await Warm();
        var first = _session.Say("Raccontami una storia");
        await claude.HearAsync();
        claude.Delta("C'era una volta");
        await Next<TextPiece>();

        var second = _session.Say("Basta così");
        var stop = await claude.InterruptedAsync();
        claude.Delta(" un re"); // still on its way: nobody must hear it
        claude.Ack(stop);
        Assert.True(claude.NothingWritten);
        claude.Aborted();
        Assert.Equal("Basta così", (await claude.HearAsync()).Text);
        claude.Say("Va bene.");
        claude.Done();
        Assert.Equal("Va bene.", await TextOf(second));
        Assert.Equal(second, (await Next<TurnEnded>()).Turn);
        Assert.True(second > first);
    }

    [Fact]
    public async Task What_claude_never_read_is_told_again_with_the_next_sentence()
    {
        var claude = await Warm();
        _session.Say("Apri Blender");
        var (_, id) = await claude.HearAsync();
        _session.Interrupt();
        var stop = await claude.InterruptedAsync();
        claude.Ack(stop, id); // cancelled before it began: no result follows

        _session.Say("Anzi, Spotify");
        var (text, _) = await claude.HearAsync();
        Assert.StartsWith("Apri Blender\n", text);
        Assert.Contains("interrotto", text);
        Assert.EndsWith("\nAnzi, Spotify", text);
    }

    [Fact]
    public async Task Interrupting_before_claude_is_ready_sends_nothing_until_the_next_sentence()
    {
        _claude.AutoReady = false;
        _session.Say("Apri Blender");
        var claude = await _claude.NextAsync();
        await claude.ReadAsync();
        _session.Interrupt();
        claude.Ready();
        await _session.Warmed.WaitAsync(TimeSpan.FromSeconds(10));
        Assert.True(claude.NothingWritten);
        _session.Say("Lascia stare");
        Assert.EndsWith("\nLascia stare", (await claude.HearAsync()).Text);
    }

    [Fact]
    public async Task An_interrupt_that_does_not_work_within_3_seconds_restarts_claude_in_the_same_conversation()
    {
        var claude = await Warm();
        _session.Say("Raccontami una storia");
        await claude.HearAsync();
        claude.Init();
        claude.Delta("C'era");
        await Next<TextPiece>();
        var second = _session.Say("Basta");
        await claude.InterruptedAsync();

        _time.Advance(TimeSpan.FromSeconds(3));
        await claude.Gone;
        Assert.True(claude.Killed);
        var again = await _claude.NextAsync();
        Assert.True(again.Start.Resume);
        Assert.Equal(claude.Start.SessionId, again.Start.SessionId);
        Assert.Equal("Basta", (await again.HearAsync()).Text);
        again.Say("Ok, smetto.");
        Assert.Equal("Ok, smetto.", await TextOf(second));
    }

    [Fact]
    public async Task Approvals_go_out_and_their_answers_come_back()
    {
        var claude = await Warm();
        var turn = _session.Say("Crea una cartella");
        await claude.HearAsync();
        claude.Tool("PowerShell", "t1");
        Assert.Equal("PowerShell", (await Next<ToolStarted>()).Tool);
        claude.Ask("r1", "PowerShell", new { command = "mkdir prova" });
        var wanted = await Next<ApprovalWanted>();
        Assert.Equal((turn, "r1", "PowerShell"), (wanted.Turn, wanted.RequestId, wanted.Tool));
        Assert.Equal("mkdir prova", wanted.Input.GetProperty("command").GetString());

        _session.Answer("r1", true, new JsonObject { ["command"] = "mkdir prova" }, null);
        var yes = await claude.AnsweredAsync("r1");
        Assert.Equal("allow", yes.GetProperty("behavior").GetString());
        Assert.Equal("mkdir prova", yes.GetProperty("updatedInput").GetProperty("command").GetString());

        claude.Ask("r2", "PowerShell", new { command = "mkdir altra" });
        await Next<ApprovalWanted>();
        _session.Answer("r2", false, null, "No.");
        _session.Answer("r2", true, [], null); // too late: already answered
        var no = await claude.AnsweredAsync("r2");
        Assert.Equal(("deny", "No."), (no.GetProperty("behavior").GetString(), no.GetProperty("message").GetString()));
        Assert.True(claude.NothingWritten);

        claude.Ask("r3", "PowerShell", new { command = "mkdir terza" });
        await Next<ApprovalWanted>();
        claude.Withdraw("r3");
        Assert.Equal("r3", (await Next<ApprovalGone>()).RequestId);
    }

    [Fact]
    public async Task A_crash_before_any_tool_repeats_the_sentence_in_the_same_conversation()
    {
        var claude = await Warm();
        var turn = _session.Say("Come va?");
        await claude.HearAsync();
        claude.Init();
        claude.Delta("Bene");
        await Next<TextPiece>();
        claude.Exit();

        Assert.Equal(turn, (await Next<Restarted>()).Turn);
        var again = await _claude.NextAsync();
        Assert.True(again.Start.Resume);
        Assert.Equal("Come va?", (await again.HearAsync()).Text);
        again.Say("Tutto bene.");
        Assert.Equal("Tutto bene.", await TextOf(turn));
    }

    [Fact]
    public async Task A_crash_during_a_tool_asks_instead_of_doing_it_twice()
    {
        var claude = await Warm();
        var turn = _session.Say("Sposta le foto");
        await claude.HearAsync();
        claude.Init();
        claude.Tool("PowerShell", "t1");
        await Next<ToolStarted>();
        claude.Exit();

        var end = await Next<TurnEnded>();
        Assert.Equal(turn, end.Turn);
        Assert.Equal(ClaudeFailureKind.Unknown, end.Failure!.Kind);
        Assert.Contains("continu", end.Failure.Sentence(_time.GetUtcNow()));

        var again = await _claude.NextAsync();
        await _session.Warmed.WaitAsync(TimeSpan.FromSeconds(10));
        Assert.True(again.NothingWritten);
        _session.Say("Sì");
        var (text, _) = await again.HearAsync();
        Assert.Contains("controlla", text);
        Assert.EndsWith("\nSì", text);
    }

    [Fact]
    public async Task Two_crashes_in_a_minute_stop_and_explain()
    {
        var claude = await Warm();
        var turn = _session.Say("Come va?");
        await claude.HearAsync();
        claude.Exit();
        await Next<Restarted>();
        var again = await _claude.NextAsync();
        await again.HearAsync();
        again.Exit();
        var end = await Next<TurnEnded>();
        Assert.Equal(turn, end.Turn);
        Assert.Equal(ClaudeFailureKind.Unknown, end.Failure!.Kind);
        Assert.True(_claude.NoneStarted);

        _session.Say("Riprova"); // the user insists: a new start
        Assert.Equal("Riprova", (await (await _claude.NextAsync()).HearAsync()).Text);
    }

    [Fact]
    public async Task Two_crashes_far_apart_are_not_a_problem()
    {
        var claude = await Warm();
        claude.Exit();
        var second = await _claude.NextAsync();
        await _session.Warmed.WaitAsync(TimeSpan.FromSeconds(10));
        _time.Advance(TimeSpan.FromSeconds(61));
        second.Exit();
        await _claude.NextAsync();
    }

    [Fact]
    public async Task A_conversation_that_cannot_be_resumed_starts_again_from_zero_and_says_it_to_claude()
    {
        var claude = await Warm();
        _session.Say("Ciao");
        await claude.HearAsync();
        claude.Init();
        claude.Done("Ciao.");
        await TextOf(1);
        await Next<TurnEnded>();
        _claude.AutoReady = false;
        claude.Exit();
        var resumed = await _claude.NextAsync();
        Assert.True(resumed.Start.Resume);
        resumed.Exit(); // "No conversation found"

        var fresh = await _claude.NextAsync();
        Assert.False(fresh.Start.Resume);
        Assert.NotEqual(claude.Start.SessionId, fresh.Start.SessionId);
        Assert.True(_own.Contains(fresh.Start.SessionId));
        fresh.Ready();
        await fresh.ReadAsync();
        _session.Say("Ci sei?");
        Assert.Contains("non ricordi", (await fresh.HearAsync()).Text);
    }

    [Fact]
    public async Task A_silent_claude_is_restarted_but_not_while_a_tool_or_a_question_is_open()
    {
        var claude = await Warm();
        _session.Say("Cerca");
        await claude.HearAsync();
        claude.Init();
        claude.Ask("r1", "PowerShell", new { command = "x" });
        await Next<ApprovalWanted>();
        _time.Advance(TimeSpan.FromSeconds(91));
        Assert.False(claude.Killed);
        _session.Answer("r1", false, null, "No.");
        await claude.AnsweredAsync("r1");

        _time.Advance(TimeSpan.FromSeconds(91));
        await claude.Gone;
        Assert.True(claude.Killed);
        await Next<Restarted>();
        Assert.Equal("Cerca", (await (await _claude.NextAsync()).HearAsync()).Text);
    }

    [Fact]
    public async Task A_start_that_takes_more_than_90_seconds_is_tried_again_once()
    {
        _claude.AutoReady = false;
        var turn = _session.Say("Ciao");
        var slow = await _claude.NextAsync();
        await slow.ReadAsync();
        _time.Advance(TimeSpan.FromSeconds(89));
        Assert.False(slow.Killed);
        _time.Advance(TimeSpan.FromSeconds(1));
        await slow.Gone;
        var second = await _claude.NextAsync();
        await second.ReadAsync();
        second.Exit();
        TurnEnded end;
        while (true)
        {
            using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            if (await _events.Reader.ReadAsync(limit.Token) is TurnEnded e) { end = e; break; }
        }
        Assert.Equal((turn, ClaudeFailureKind.Unknown), (end.Turn, end.Failure!.Kind));
    }

    [Theory]
    [InlineData("authentication_failed", "no_credential", null, ClaudeFailureKind.Login)]
    [InlineData("rate_limit", null, 429, ClaudeFailureKind.Limit)]
    [InlineData("billing_error", null, null, ClaudeFailureKind.Limit)]
    [InlineData("server_error", "connection_failed", null, ClaudeFailureKind.Network)]
    [InlineData(null, null, 529, ClaudeFailureKind.Network)]
    [InlineData(null, null, 401, ClaudeFailureKind.Login)]
    [InlineData("something_new", null, null, ClaudeFailureKind.Unknown)]
    public async Task Errors_have_a_kind_and_never_their_raw_text(string? error, string? apiError, int? status, ClaudeFailureKind kind)
    {
        var claude = await Warm();
        _session.Say("Ciao");
        await claude.HearAsync();
        claude.Failed(error, apiError, status);
        Assert.Equal(kind, (await Next<TurnEnded>()).Failure!.Kind);
    }

    [Fact]
    public async Task After_a_lost_login_the_next_sentence_uses_a_new_process()
    {
        var claude = await Warm();
        _session.Say("Ciao");
        await claude.HearAsync();
        claude.Init();
        claude.Failed("authentication_failed");
        await Next<TurnEnded>();
        await claude.Gone;
        Assert.True(claude.Closed);
        _session.Say("E adesso?");
        Assert.Equal("E adesso?", (await (await _claude.NextAsync()).HearAsync()).Text);
    }

    [Fact]
    public async Task The_limit_says_when_it_ends()
    {
        var claude = await Warm();
        _session.Say("Ciao");
        await claude.HearAsync();
        claude.Line(new { type = "rate_limit_event", rate_limit_info = new { status = "rejected", resetsAt = _time.GetUtcNow().AddHours(4).ToUnixTimeSeconds(), rateLimitType = "five_hour" } });
        claude.Failed("rate_limit");
        var failure = (await Next<TurnEnded>()).Failure!;
        Assert.Equal("Hai finito l'uso di Claude per ora. Torna disponibile oggi alle 14 e 41.", failure.Sentence(_time.GetUtcNow().ToOffset(TimeSpan.FromHours(1))));
    }

    [Fact]
    public async Task Without_claude_on_the_pc_it_says_so()
    {
        _claude.Missing = true;
        var turn = _session.Say("Ciao");
        var end = await Next<TurnEnded>();
        Assert.Equal((turn, ClaudeFailureKind.Missing), (end.Turn, end.Failure!.Kind));
        _claude.Missing = false;
        _session.Say("Adesso?");
        Assert.Equal("Adesso?", (await (await _claude.NextAsync()).HearAsync()).Text);
    }

    [Fact]
    public async Task Broken_and_unknown_lines_are_skipped()
    {
        var claude = await Warm();
        var turn = _session.Say("Ciao");
        await claude.HearAsync();
        claude.Raw("{\"type\":\"assist");
        claude.Raw("");
        claude.Raw("[1,2]");
        claude.Raw("\"testo\"");
        claude.Raw("{\"type\":\"something_new\",\"event\":7}");
        claude.Raw("{\"type\":\"stream_event\",\"event\":{\"type\":\"content_block_delta\"}}");
        claude.Raw("{\"type\":\"stream_event\",\"parent_tool_use_id\":\"t9\",\"event\":{\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"di un altro\"}}}");
        claude.Say("Ciao.");
        Assert.Equal("Ciao.", await TextOf(turn));
    }

    [Fact]
    public async Task A_slow_link_is_told_from_the_second_attempt()
    {
        var claude = await Warm();
        var turn = _session.Say("Ciao");
        await claude.HearAsync();
        claude.Line(new { type = "system", subtype = "api_retry", attempt = 1, max_retries = 5, retry_delay_ms = 500 });
        claude.Line(new { type = "system", subtype = "api_retry", attempt = 2, max_retries = 5, retry_delay_ms = 1100 });
        claude.Line(new { type = "system", subtype = "api_retry", attempt = 3, max_retries = 5, retry_delay_ms = 2400 });
        Assert.Equal(turn, (await Next<Slow>()).Turn);
        claude.Done("Eccomi.");
        await Next<TextPiece>();
    }

    [Fact]
    public async Task Closing_interrupts_the_turn_and_lets_claude_leave()
    {
        var claude = await Warm();
        _session.Say("Ciao");
        await claude.HearAsync();
        await _session.DisposeAsync();
        await claude.InterruptedAsync();
        Assert.True(claude.Closed);
        Assert.True(_claude.NoneStarted);
        Assert.False(_events.Reader.TryRead(out _));
    }
}
