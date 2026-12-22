using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using YnaLab.Bridge.Call;

namespace YnaLab.Bridge.Tests.Call;

/// <summary>Something around the call fails: the user must never be left in silence.</summary>
public class CallTroubleTests : IAsyncDisposable
{
    private readonly CallApp _app = new();

    public ValueTask DisposeAsync() => _app.DisposeAsync();

    private static string? Str(JsonElement e, string name) => e.GetProperty(name).GetString();

    [Fact]
    public async Task When_the_chats_cannot_be_read_the_call_goes_on_without_them()
    {
        _app.Chats.Broken = true;
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Che ore sono?");
        await phone.NextAsync("heard");
        Assert.EndsWith("Che ore sono?", (await claude.HearAsync()).Text);
        claude.Say("Sono le dieci.");
        Assert.Equal("Sono le dieci.", await phone.SentenceAsync());
    }

    [Fact]
    public async Task When_the_chats_cannot_be_read_the_morning_call_starts_anyway()
    {
        _app.Chats.Broken = true;
        var (phone, claude) = await _app.CallAsync(mode: "briefing");
        Assert.Contains("parla tu per primo", (await claude.HearAsync()).Text);
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task A_question_that_cannot_be_written_is_refused_and_does_not_block_claude()
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Digli di sì");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        _app.Chats.Broken = true;
        claude.Ask("q1", "mcp__ynalab__chat_send", new { chat = "Rendering", text = "Sì" });
        Assert.Equal("deny", Str(await claude.AnsweredAsync("q1"), "behavior"));
        await phone.DisposeAsync();
    }

    [Fact]
    public async Task A_voice_that_cannot_be_loaded_does_not_stop_the_call()
    {
        _app.Speaker.CannotWarm = true;
        var (phone, _) = await _app.CallAsync(voice: "voce");
        await phone.DisposeAsync();
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task What_claude_code_writes_by_itself_is_never_read_aloud(bool isError)
    {
        var (phone, claude) = await _app.CallAsync();
        await phone.SayAsync("Come va?");
        await phone.NextAsync("heard");
        await claude.HearAsync();
        claude.Synthetic("Prompt is too long", isError);
        var end = await phone.NextAsync("turn_end");
        Assert.Equal("error", Str(end, "outcome"));
        Assert.Equal("Qualcosa è andato storto. Me lo ripeti?", Str(end, "text"));
    }

    [Fact]
    public async Task A_claude_that_gave_up_before_the_call_is_started_again_when_the_call_opens()
    {
        _app.Claude.Missing = true;
        _app.Bus.PhoneArrives();
        await CallApp.WaitUntilAsync(() => _app.Claude.Refused == 1);
        _app.Claude.Missing = false;
        await using var phone = await _app.DialAsync();
        await phone.NextAsync("ready");
        await _app.Claude.NextAsync();
    }

    [Fact]
    public async Task While_claude_is_starting_the_phone_knows_it()
    {
        _app.Claude.AutoReady = false;
        await using var phone = await _app.DialAsync();
        Assert.True((await phone.NextAsync("ready")).GetProperty("starting").GetBoolean());
        (await _app.Claude.NextAsync()).Ready();
        await phone.NextAsync("started");
        phone.Drop();
        await using var again = await _app.DialAsync(callId: phone.CallId, lastSeq: phone.LastSeq);
        Assert.False((await again.NextAsync("ready")).GetProperty("starting").GetBoolean());
    }

    [Fact]
    public async Task A_phone_that_calls_while_the_bridge_is_closing_is_told_so()
    {
        _app.App.Services.GetRequiredService<CallDesk>().BeginStop();
        await using var phone = await _app.DialAsync();
        Assert.Contains("chiudendo", Str(await phone.NextAsync("ended"), "text"));
        Assert.Equal(0, _app.Claude.Count);
    }
}
