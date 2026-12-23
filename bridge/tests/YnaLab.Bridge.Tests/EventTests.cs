using System.Net.WebSockets;
using System.Text.Json;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Events;
using YnaLab.Bridge.Media;

namespace YnaLab.Bridge.Tests;

/// <summary>/ws/events: hello, numbers, coming back after a drop, live topics.</summary>
public sealed class EventTests : IDisposable
{
    private readonly ChatLab _lab = new();

    public void Dispose() => _lab.Dispose();

    private EventBus Bus => _lab.Get<EventBus>();
    private static long Seq(JsonElement message) => message.GetProperty("seq").GetInt64();
    private static string Type(JsonElement message) => message.GetProperty("type").GetString()!;
    private Task<WsClient> ConnectAsync(long? since = null) => WsClient.ConnectAsync(_lab.App, "/ws/events", since is null ? null : $"since={since}");

    [Fact]
    public async Task Hello_carries_the_open_chats_and_the_state_of_the_pc()
    {
        var open = _lab.Chat(@"C:\Lavori\Aperta");
        open.Human("Ciao");
        _lab.Open(open);
        _lab.Chat(@"C:\Lavori\Chiusa").Human("Ciao");
        await _lab.LookAsync();
        await using var phone = await ConnectAsync();
        var hello = await phone.ReceiveAsync();
        Assert.Equal(["type", "seq", "unread", "chats", "status", "media", "volume"], hello.EnumerateObject().Select(p => p.Name));
        Assert.Equal("hello", Type(hello));
        Assert.Equal(open.Id, Assert.Single(hello.GetProperty("chats").EnumerateArray()).GetProperty("id").GetString());
        Assert.Equal(12, hello.GetProperty("status").GetProperty("cpu").GetDouble());
        Assert.Equal(JsonValueKind.Null, hello.GetProperty("media").ValueKind);
        Assert.Equal(40, hello.GetProperty("volume").GetInt32());
    }

    [Fact]
    public async Task A_pc_that_does_not_answer_still_says_hello()
    {
        _lab.Pc.IsBroken = true;
        await using var phone = await ConnectAsync();
        var hello = await phone.ReceiveAsync();
        foreach (var place in new[] { "status", "media", "volume" }) Assert.Equal(JsonValueKind.Null, hello.GetProperty(place).ValueKind);
    }

    [Fact]
    public async Task Every_phone_receives_every_event_with_a_growing_number()
    {
        await using var one = await ConnectAsync();
        await using var two = await ConnectAsync();
        var start = Seq(await one.ReceiveAsync());
        await two.ReceiveAsync();
        Bus.Publish(new { type = "notice", code = "audio", text = "È così" });
        Bus.Publish(new { type = "notice", code = "audio", text = "ancora" });
        foreach (var phone in new[] { one, two })
        {
            var first = await phone.ReceiveAsync();
            Assert.Equal(["type", "seq", "code", "text"], first.EnumerateObject().Select(p => p.Name));
            Assert.Equal((start + 1, "È così"), (Seq(first), first.GetProperty("text").GetString()));
            Assert.Equal(start + 2, Seq(await phone.ReceiveAsync()));
        }
    }

    [Fact]
    public async Task Coming_back_after_a_drop_gives_what_was_missed()
    {
        long last;
        await using (var phone = await ConnectAsync())
        {
            await phone.ReceiveAsync();
            Bus.Publish(new { type = "notice", text = "uno" });
            last = Seq(await phone.ReceiveAsync());
        }
        Bus.Publish(new { type = "chat", chat = new { id = "a", state = "working" } });
        Bus.Publish(new { type = "notice", text = "due" });
        Bus.Publish(new { type = "chat", chat = new { id = "a", state = "done" } });
        Bus.Publish(new { type = "status", status = 1 });

        await using var back = await ConnectAsync(last);
        var hello = await back.ReceiveAsync();
        // If the line drops again before the missed events have arrived, the phone must still ask from there.
        Assert.Equal(("hello", last), (Type(hello), Seq(hello)));
        Assert.Equal("due", (await back.ReceiveAsync()).GetProperty("text").GetString());
        var chat = await back.ReceiveAsync();
        Assert.Equal((last + 3, "done"), (Seq(chat), chat.GetProperty("chat").GetProperty("state").GetString()));
        Bus.Publish(new { type = "notice", text = "tre" });
        Assert.Equal("tre", (await back.ReceiveAsync()).GetProperty("text").GetString());

        await using var again = await ConnectAsync(last + 5);
        Assert.Equal(last + 5, Seq(await again.ReceiveAsync()));
    }

    [Fact]
    public async Task Who_was_away_too_long_is_told_to_start_again()
    {
        await using var phone = await ConnectAsync();
        var last = Seq(await phone.ReceiveAsync());
        for (var i = 0; i < 501; i++) Bus.Publish(new { type = "notice", i });
        await using var back = await ConnectAsync(last);
        Assert.Equal("reset", Type(await back.ReceiveAsync()));
        var hello = await back.ReceiveAsync();
        Assert.Equal(("hello", last + 501), (Type(hello), Seq(hello)));
        Bus.Publish(new { type = "fine" });
        Assert.Equal("fine", Type(await back.ReceiveAsync()));

        await using var justInTime = await ConnectAsync(last + 2);
        await justInTime.ReceiveAsync();
        Assert.Equal("notice", Type(await justInTime.ReceiveAsync()));
    }

    [Fact]
    public void A_number_from_before_a_restart_is_too_old()
    {
        var time = new FakeTimeProvider(ChatLab.Start);
        var before = new EventBus(time);
        for (var i = 0; i < 50; i++) before.Publish(new { type = "notice" });
        var last = before.Join(new EventListener(), null).Seq;
        time.Advance(TimeSpan.FromSeconds(1));
        var after = new EventBus(time);
        Assert.True(after.Join(new EventListener(), last).IsLost);
        Assert.False(after.Join(new EventListener(), null).IsLost);
        Assert.True(after.Join(new EventListener(), last * 2).IsLost);
    }

    [Fact]
    public async Task A_phone_that_does_not_read_holds_up_nobody_and_starts_again()
    {
        var bus = new EventBus(new FakeTimeProvider(ChatLab.Start));
        var dead = new EventListener();
        var alive = new EventListener();
        bus.Join(dead, null);
        bus.Join(alive, null);
        for (var i = 0; i < 1000; i++)
        {
            bus.Publish(new { type = "notice", i });
            Assert.Contains($"\"i\":{i}", System.Text.Encoding.UTF8.GetString(await alive.NextAsync(CancellationToken.None)));
        }
        Assert.True(dead.IsBehind);
        Assert.False(alive.IsBehind);
        Assert.True(bus.Join(dead, 0).IsLost);
        Assert.False(dead.IsBehind);
        Assert.Equal(2, bus.Listeners);
    }

    [Fact]
    public async Task Live_topics_reach_only_who_watches_them()
    {
        var topics = _lab.Get<LiveTopics>();
        _lab.Pc.Playing = Playing(10_000);
        await using var watching = await ConnectAsync();
        await using var other = await ConnectAsync();
        await watching.ReceiveAsync();
        await other.ReceiveAsync();
        Assert.False(Bus.IsWatched("status"));

        await watching.SendAsync(new { type = "watch", topics = new[] { "status", "media", "mai-visto" } });
        await UntilAsync(() => Bus.IsWatched("media"));
        await topics.TickAsync();
        Assert.Equal("status", Type(await watching.ReceiveAsync()));
        var media = await watching.ReceiveAsync();
        Assert.Equal(["type", "seq", "media", "volume"], media.EnumerateObject().Select(p => p.Name));
        Assert.Equal("Canzone", media.GetProperty("media").GetProperty("title").GetString());

        Bus.Publish(new { type = "notice" });
        Assert.Equal("notice", Type(await other.ReceiveAsync()));

        await watching.SendAsync(new { type = "watch", topics = Array.Empty<string>() });
        await UntilAsync(() => !Bus.IsWatched("status"));
    }

    [Fact]
    public async Task Status_comes_every_two_seconds_and_media_only_when_something_changes()
    {
        var topics = _lab.Get<LiveTopics>();
        var phone = new EventListener();
        Bus.Join(phone, null);
        Bus.Watch(phone, ["status", "media"]);
        List<string> told = [];
        async Task AfterAsync(double seconds, MediaState? state)
        {
            told.Clear();
            _lab.Pc.Playing = state;
            _lab.Time.Advance(TimeSpan.FromSeconds(seconds));
            await topics.TickAsync();
            Bus.Publish(new { type = "fine" });
            while (JsonDocument.Parse(await phone.NextAsync(CancellationToken.None)).RootElement is var m && Type(m) != "fine") told.Add(Type(m));
        }

        await AfterAsync(0, Playing(0));
        Assert.Equal(["status", "media"], told);
        await AfterAsync(1, Playing(1000));
        Assert.Empty(told); // the song goes on by itself on the phone too
        await AfterAsync(1, Playing(2300));
        Assert.Equal(["status"], told);
        await AfterAsync(1, Playing(60_000));
        Assert.Equal(["media"], told); // moved forward
        await AfterAsync(1, Playing(61_000) with { IsPlaying = false });
        Assert.Equal(["status", "media"], told);
        await AfterAsync(1, Playing(61_000) with { IsPlaying = false });
        Assert.Empty(told);
        _lab.Pc.Volume = 41;
        await AfterAsync(0.5, Playing(61_000) with { IsPlaying = false });
        Assert.Equal(["media"], told);
        await AfterAsync(0.4, null);
        Assert.Equal(["media"], told);
        Bus.Watch(phone, ["media"]); // who begins to watch is told at once
        await AfterAsync(0, null);
        Assert.Equal(["media"], told);
    }

    [Fact]
    public async Task The_bridge_follows_the_chats_and_the_pc_by_itself()
    {
        using var lab = new ChatLab(follows: true);
        await lab.LookAsync(); // what is there at the start is not news
        await using var phone = await WsClient.ConnectAsync(lab.App, "/ws/events");
        await phone.ReceiveTypeAsync("hello");
        var chat = lab.Chat();
        chat.Human("Rifai la cucina");
        var told = await phone.ReceiveTypeAsync("chat");
        Assert.Equal(chat.Id, told.GetProperty("chat").GetProperty("id").GetString());

        await phone.SendAsync(new { type = "watch", topics = new[] { "status" } });
        await phone.ReceiveTypeAsync("status");
    }

    [Fact]
    public async Task Changes_of_the_chats_are_told_but_not_the_time_alone()
    {
        var file = _lab.Chat();
        file.Human("Ciao");
        await _lab.LookAsync();
        await using var phone = await ConnectAsync();
        await phone.ReceiveAsync();

        var session = _lab.Open(file);
        await _lab.LookAsync();
        Assert.Equal("working", (await phone.ReceiveTypeAsync("chat")).GetProperty("chat").GetProperty("state").GetString());
        file.After(5).Tool("Read", id: "t1");
        await _lab.LookAsync();
        Assert.Equal("Legge un file", (await phone.ReceiveTypeAsync("chat")).GetProperty("chat").GetProperty("activity").GetString());
        file.After(5).Tool("Read", id: "t2");
        await _lab.LookAsync();
        await _lab.LookAsync();
        Bus.Publish(new { type = "fine" });
        Assert.Equal("fine", Type(await phone.ReceiveAsync()));
        session.Closes();
        await _lab.LookAsync();
        Assert.Equal("closed", (await phone.ReceiveTypeAsync("chat")).GetProperty("chat").GetProperty("state").GetString());
    }

    [Fact]
    public async Task Who_connected_during_the_first_reading_loads_the_lists_again()
    {
        await using var early = await ConnectAsync();
        await early.ReceiveAsync();
        _lab.Chat().Human("Ciao");
        await _lab.LookAsync();
        Assert.Equal("reset", Type(await early.ReceiveAsync()));
        await _lab.LookAsync();
        Bus.Publish(new { type = "fine" });
        Assert.Equal("fine", Type(await early.ReceiveAsync()));
    }

    [Fact]
    public async Task Nonsense_from_a_phone_is_ignored()
    {
        await using var phone = await ConnectAsync();
        await phone.ReceiveAsync();
        await phone.SendAsync(new { type = "watch", topics = "status" });
        await phone.SendAsync(new[] { 1 });
        await phone.SendAsync(new { type = "watch", topics = new object[] { 1, "status" }, filler = new string('x', 20_000) });
        await phone.SendAsync(new { type = "watch", topics = new object[] { 1, "status" } });
        await UntilAsync(() => Bus.IsWatched("status"));
        Assert.Equal(1, Bus.Listeners);
    }

    [Fact]
    public async Task Connections_are_counted_and_announced()
    {
        List<int> counts = [];
        Bus.Connected += counts.Add;
        await using (var phone = await ConnectAsync()) await phone.ReceiveAsync();
        await UntilAsync(() => Bus.Listeners == 0);
        Assert.Equal([1], counts);
    }

    private static MediaState Playing(long positionMs) => new("Canzone", "Artista", null, 200_000, positionMs, true, false, "off", "Spotify", false, false);

    [Fact]
    public async Task A_slow_phone_that_goes_away_while_it_starts_again_is_not_counted_forever()
    {
        var bus = _lab.Get<EventBus>();
        var phone = new SlowPhone();
        var running = _lab.Get<EventSocket>().RunAsync(phone, null, CancellationToken.None);
        for (var i = 0; i < 300; i++) bus.Publish(new { type = "read", ids = Array.Empty<string>(), unread = 0 });
        await phone.IsTaking.Task.WaitAsync(TimeSpan.FromSeconds(10));
        phone.GoesAway.SetResult();
        await running.WaitAsync(TimeSpan.FromSeconds(10));
        Assert.Equal(0, bus.Listeners);
    }

    /// <summary>Takes hello, then stops at the first event until the bridge gives up: that one still goes through.</summary>
    private sealed class SlowPhone : WebSocket
    {
        private int _taken;
        public TaskCompletionSource IsTaking { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public TaskCompletionSource GoesAway { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

        public override async Task SendAsync(ArraySegment<byte> buffer, WebSocketMessageType type, bool isEnd, CancellationToken ct)
        {
            if (++_taken == 1) return;
            ct.ThrowIfCancellationRequested();
            IsTaking.TrySetResult();
            try { await Task.Delay(Timeout.Infinite, ct); }
            catch (OperationCanceledException) { }
        }

        public override async Task<WebSocketReceiveResult> ReceiveAsync(ArraySegment<byte> buffer, CancellationToken ct)
        {
            await GoesAway.Task.WaitAsync(ct);
            return new WebSocketReceiveResult(0, WebSocketMessageType.Close, true);
        }

        public override WebSocketCloseStatus? CloseStatus => null;
        public override string? CloseStatusDescription => null;
        public override string? SubProtocol => null;
        public override WebSocketState State => WebSocketState.Open;
        public override void Abort() { }
        public override void Dispose() { }
        public override Task CloseAsync(WebSocketCloseStatus status, string? description, CancellationToken ct) => Task.CompletedTask;
        public override Task CloseOutputAsync(WebSocketCloseStatus status, string? description, CancellationToken ct) => Task.CompletedTask;
    }

    private static async Task UntilAsync(Func<bool> condition)
    {
        using var late = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        while (!condition()) await Task.Delay(5, late.Token);
    }
}
