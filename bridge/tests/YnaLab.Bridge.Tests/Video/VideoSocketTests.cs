using System.Buffers.Binary;
using System.Net.WebSockets;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using YnaLab.Bridge.Screen;
using YnaLab.Bridge.Screen.Video;

namespace YnaLab.Bridge.Tests.Video;

/// <summary>A monitor that changes when the test says so. The picture is the number of the encoding, then "K" for a key one.</summary>
internal sealed class PretendFeed(PretendFeeds owner, string codec, int width, int height, int videoWidth, Action<EncodedPicture> onPicture) : IVideoFeed
{
    private int _changes = owner.IsOff && codec == VideoFormat.H264 ? 0 : 1;
    private byte _count;
    private volatile bool _isLost, _isBusy;
    public volatile bool GivesNothing;
    public readonly List<int> Rates = [];
    public bool IsClosed { get; private set; }
    public PointerShape? NextShape;

    public VideoFormat Format => new(codec, width, height, videoWidth, height * videoWidth / width);
    public int Passes { get; set; }
    public PointerShape? NewShape { get; private set; }
    public void Change() => Interlocked.Increment(ref _changes);
    public void Lose() => _isLost = true;

    public FeedStep Wait(int milliseconds)
    {
        NewShape = Interlocked.Exchange(ref NextShape, null);
        if (owner.Breaks) throw new InvalidOperationException("the driver fell");
        if (_isLost) return FeedStep.Lost;
        if (Volatile.Read(ref _changes) > 0)
        {
            Interlocked.Decrement(ref _changes);
            return FeedStep.Picture;
        }
        Thread.Sleep(1);
        return FeedStep.Nothing;
    }

    public bool IsReady() => !_isBusy;

    /// <summary>What the next change is like, and how heavy its picture.</summary>
    public double Changed { get; set; }
    public volatile int Weight = 2;
    public readonly List<int> Floors = [];

    public void Encode(bool key, int floor)
    {
        lock (Floors) Floors.Add(floor);
        var data = new byte[Weight];
        Changed = 0;
        (data[0], data[1]) = (++_count, key ? (byte)'K' : (byte)'-');
        if (GivesNothing) _isBusy = true;
        else onPicture(new(data, key, 1_234_567 * (System.Diagnostics.Stopwatch.Frequency / 1_000_000)));
    }

    public void SetBitrate(int bitsPerSecond) => Rates.Add(bitsPerSecond);
    public void Dispose() => IsClosed = true;
}

internal sealed class PretendFeeds : IVideoFeeds
{
    public readonly List<PretendFeed> Opened = [];
    public volatile bool HasNoEncoder, IsBroken, Breaks, GivesNothing, IsOff, IsLostAtOnce;

    public IVideoFeed Open(ScreenInfo screen, string codec, int maxWidth, int bitrate, Action<EncodedPicture> onPicture)
    {
        if (codec == VideoFormat.H264 && HasNoEncoder) throw new NotSupportedException("none");
        if (codec == VideoFormat.H264 && IsBroken) throw new InvalidOperationException("broken");
        var feed = new PretendFeed(this, codec, screen.Width, screen.Height, maxWidth, onPicture) { GivesNothing = GivesNothing && codec == VideoFormat.H264 };
        if (IsLostAtOnce && codec == VideoFormat.H264) feed.Lose();
        lock (Opened) Opened.Add(feed);
        return feed;
    }

    public PretendFeed Last { get { lock (Opened) return Opened[^1]; } }
    public int Count { get { lock (Opened) return Opened.Count; } }
}

internal sealed class PretendDesktop : IDesktop
{
    public volatile bool IsLocked, IsAdministrator;
    public (int X, int Y, bool Showing) At = (100, 200, true);
    public bool IsUsable() => !IsLocked;
    public bool IsAdministratorInFront() => IsAdministrator;
    public (int X, int Y, bool Showing) Pointer() => At;
}

internal sealed class PretendDisplay : IDisplay
{
    public int On;
    public IDisposable KeepOn()
    {
        Interlocked.Increment(ref On);
        return new Request(this);
    }

    private sealed class Request(PretendDisplay display) : IDisposable
    {
        public void Dispose() => Interlocked.Decrement(ref display.On);
    }
}

public sealed class VideoSocketTests : IDisposable
{
    private readonly FakeScreens _screens = new();
    private readonly FakeInjector _input = new();
    private readonly PretendFeeds _feeds = new();
    private readonly PretendDesktop _desktop = new();
    private readonly PretendDisplay _display = new();
    private readonly TestApp _app;

    public VideoSocketTests() => _app = new(s =>
    {
        s.AddSingleton<IScreens>(_screens);
        s.AddSingleton<IInputInjector>(_input);
        s.AddSingleton<IDisplay>(_display);
        s.AddSingleton(new VideoTools(_screens, _feeds, _desktop, _input, NullLogger.Instance) { EncoderPatience = TimeSpan.FromMilliseconds(150), MonitorPatience = TimeSpan.FromMilliseconds(300) });
    });

    public void Dispose() => _app.Dispose();

    private sealed record Picture(byte Kind, bool IsKey, int Epoch, uint Number, long At, byte[] Data);

    /// <summary>The phone: keeps what it has not been asked for, so the order of texts and pictures does not matter.</summary>
    private sealed class Phone(WsClient ws) : IAsyncDisposable
    {
        private readonly List<JsonElement> _texts = [];
        private readonly Queue<Picture> _pictures = new();
        public WsClient Socket => ws;
        public Task SendAsync(object message) => ws.SendAsync(message);

        private async Task ReadAsync(int timeout)
        {
            var (type, data) = await ws.ReceiveRawAsync(timeout);
            if (type == WebSocketMessageType.Text) _texts.Add(JsonDocument.Parse(data).RootElement);
            else _pictures.Enqueue(new(data[0], (data[1] & 1) != 0, BinaryPrimitives.ReadUInt16LittleEndian(data.AsSpan(2)),
                BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(4)), BinaryPrimitives.ReadInt64LittleEndian(data.AsSpan(8)), data[16..]));
        }

        public async Task<JsonElement> TextAsync(string type, Func<JsonElement, bool>? isIt = null)
        {
            while (true)
            {
                var i = _texts.FindIndex(t => t.GetProperty("type").GetString() == type && (isIt is null || isIt(t)));
                if (i >= 0)
                {
                    var found = _texts[i];
                    _texts.RemoveAt(i);
                    return found;
                }
                await ReadAsync(5000);
            }
        }

        public Task StateAsync(string state) => TextAsync("state", s => s.GetProperty("state").GetString() == state);

        public async Task<Picture> PictureAsync(bool confirms = true)
        {
            while (_pictures.Count == 0) await ReadAsync(5000);
            var picture = _pictures.Dequeue();
            if (confirms) await SendAsync(new { type = "ack", seq = picture.Number });
            return picture;
        }

        public ValueTask DisposeAsync() => ws.DisposeAsync();
    }

    private async Task<Phone> WatchAsync(string query = "screen=0&codec=h264") => new(await WsClient.ConnectAsync(_app, "/ws/video", query));

    [Fact]
    public async Task First_the_monitor_then_a_key_picture()
    {
        await using var phone = await WatchAsync("screen=1");
        var video = await phone.TextAsync("video");
        Assert.Equal("""{"type":"video","epoch":1,"codec":"h264","x":2560,"y":0,"width":1280,"height":1024,"videoWidth":1280,"videoHeight":1024}""", video.GetRawText());
        await phone.StateAsync("ok");
        var picture = await phone.PictureAsync();
        Assert.Equal((1, true, 1, 1u, 1_234_567L), (picture.Kind, picture.IsKey, picture.Epoch, picture.Number, picture.At));
        Assert.Equal([1, (byte)'K'], picture.Data);
        _feeds.Last.Change();
        picture = await phone.PictureAsync();
        Assert.Equal((false, 2u), (picture.IsKey, picture.Number));
        Assert.Equal(1, _display.On);
    }

    [Fact]
    public async Task A_late_phone_gets_fewer_pictures_and_a_lost_one_a_key_picture()
    {
        await using var phone = await WatchAsync();
        Assert.True((await phone.PictureAsync(confirms: false)).IsKey);
        var feed = _feeds.Last;
        feed.Change();
        await phone.PictureAsync(confirms: false);
        feed.Change();
        await Task.Delay(150);
        await phone.SendAsync(new { type = "ping", t = 5.5 });
        var pong = await phone.TextAsync("pong"); // no third picture came before this
        Assert.Equal((5.5, 8000), (pong.GetProperty("t").GetDouble(), pong.GetProperty("kbps").GetInt32()));
        await phone.SendAsync(new { type = "ack", seq = 2 });
        Assert.Equal(3u, (await phone.PictureAsync(confirms: false)).Number);

        await phone.SendAsync(new { type = "refresh" });
        var again = await phone.PictureAsync();
        Assert.Equal((4u, true), (again.Number, again.IsKey));
    }

    [Fact]
    public async Task A_still_page_becomes_sharper_and_then_rests()
    {
        await using var phone = await WatchAsync();
        await phone.PictureAsync();
        _feeds.Last.Passes = 2;
        _feeds.Last.Change();
        for (var i = 0; i < 3; i++) await phone.PictureAsync();
        await Task.Delay(250);
        await phone.SendAsync(new { type = "ping", t = 1 });
        await phone.TextAsync("pong");
        _feeds.Last.Passes = 0;
        _feeds.Last.Change();
        Assert.Equal(5u, (await phone.PictureAsync()).Number);
    }

    [Fact]
    public async Task On_a_slow_network_a_new_page_comes_light_and_then_sharpens()
    {
        await using var phone = await WatchAsync();
        await phone.PictureAsync();
        var feed = _feeds.Last;
        feed.Change();
        await phone.PictureAsync();
        feed.Weight = 40_000;
        for (var i = 0; i < 5; i++)
        {
            feed.Change();
            var heavy = await phone.PictureAsync(confirms: false);
            await Task.Delay(120);
            await phone.SendAsync(new { type = "ack", seq = heavy.Number });
        }
        feed.Weight = 2;
        feed.Changed = 1;
        await Task.Delay(200);
        feed.Change();
        for (var i = 0; i < 11; i++) await phone.PictureAsync(); // the light one and ten that sharpen it
        lock (feed.Floors) Assert.Equal((18, 1), (feed.Floors.Count, feed.Floors.Count(f => f > 0)));
        lock (feed.Floors) Assert.True(feed.Floors[7] > 0);
    }

    [Fact]
    public async Task When_the_monitor_changes_it_starts_again()
    {
        await using var phone = await WatchAsync();
        await phone.PictureAsync();
        var first = _feeds.Last;
        first.Lose();
        var video = await phone.TextAsync("video", v => v.GetProperty("epoch").GetInt32() == 2);
        Assert.Equal(2560, video.GetProperty("width").GetInt32());
        var picture = await phone.PictureAsync();
        Assert.Equal((2, true), (picture.Epoch, picture.IsKey));
        Assert.True(first.IsClosed);

        _screens.Screens[0] = _screens.Screens[0] with { Width = 1920, Height = 1080 };
        video = await phone.TextAsync("video", v => v.GetProperty("epoch").GetInt32() == 3);
        Assert.Equal(1920, video.GetProperty("width").GetInt32());
    }

    [Fact]
    public async Task Locked_missing_and_administrator_are_said()
    {
        await using var phone = await WatchAsync();
        await phone.StateAsync("ok");
        _desktop.IsLocked = true;
        await phone.StateAsync("locked");
        Assert.True(_feeds.Last.IsClosed);
        _desktop.IsLocked = false;
        _desktop.IsAdministrator = true;
        await phone.StateAsync("elevated");
        _desktop.IsAdministrator = false;
        await phone.StateAsync("ok");
        var monitor = _screens.Screens[0];
        _screens.Screens[0] = monitor with { Index = 7 };
        await phone.StateAsync("missing");
        _screens.Screens[0] = monitor;
        await phone.StateAsync("ok");
    }

    [Theory]
    [InlineData("none")]
    [InlineData("broken")]
    [InlineData("silent")]
    [InlineData("off")]
    [InlineData("lost")]
    public async Task Without_the_encoder_single_pictures_come(string trouble)
    {
        (_feeds.HasNoEncoder, _feeds.IsBroken, _feeds.GivesNothing) = (trouble == "none", trouble == "broken", trouble == "silent");
        (_feeds.IsOff, _feeds.IsLostAtOnce) = (trouble == "off", trouble == "lost");
        await using var phone = await WatchAsync();
        if (trouble == "broken") await phone.StateAsync("retry");
        if (trouble == "silent")
        {
            await phone.TextAsync("video");
            _feeds.Last.Change();
        }
        await phone.TextAsync("video", v => v.GetProperty("codec").GetString() == "jpeg");
        await phone.StateAsync("ok");
        Assert.Equal(2, (await phone.PictureAsync()).Kind);
        lock (_feeds.Opened) Assert.InRange(_feeds.Opened.Count, 1, 6);
    }

    [Fact]
    public async Task A_feed_that_breaks_is_opened_again()
    {
        await using var phone = await WatchAsync();
        await phone.PictureAsync();
        _feeds.Breaks = true;
        await phone.StateAsync("retry");
        _feeds.Breaks = false;
        await phone.StateAsync("ok");
    }

    [Fact]
    public async Task The_pointer_is_told_in_pixels_of_the_monitor()
    {
        await using var phone = await WatchAsync("screen=1");
        var cursor = await phone.TextAsync("cursor");
        Assert.Equal((-2460, 200, false), (cursor.GetProperty("x").GetInt32(), cursor.GetProperty("y").GetInt32(), cursor.GetProperty("visible").GetBoolean()));
        _desktop.At = (2570, 20, true);
        cursor = await phone.TextAsync("cursor", c => c.GetProperty("visible").GetBoolean());
        Assert.Equal((10, 20), (cursor.GetProperty("x").GetInt32(), cursor.GetProperty("y").GetInt32()));

        var arrow = new PointerShape(1, 1, 0, 0, [1, 2, 3, 255]);
        foreach (var shape in new[] { arrow, new PointerShape(1, 1, 0, 0, [9, 9, 9, 255]) })
        {
            _feeds.Last.NextShape = shape;
            var told = await phone.TextAsync("cursorShape");
            Assert.Equal(Convert.ToBase64String(shape.Rgba), told.GetProperty("rgba").GetString());
        }
        _feeds.Last.NextShape = arrow;
        Assert.Equal("""{"type":"cursorShape","id":1}""", (await phone.TextAsync("cursorShape")).GetRawText());
    }

    [Fact]
    public async Task The_phone_uses_the_mouse_and_the_keyboard()
    {
        await using var phone = await WatchAsync("screen=1");
        await phone.StateAsync("ok");
        object[] messages =
        [
            new { type = "move", x = 0.0, y = 1.0 },
            new { type = "button", button = "left", down = true },
            new { type = "button", button = "left", down = true },
            new { type = "button", button = "left", down = false },
            new { type = "button", button = "nose", down = true },
            new { type = "wheel", dx = 0, dy = -34.4 },
            new { type = "text", erase = 2, text = "ciao\nmondo 👋" },
            new { type = "text", erase = 0, text = "" },
            new { type = "key", key = "ctrl+shift+left" },
            new { type = "key", key = "down", count = 3 },
            new { type = "move" },
            new { nothing = true },
            new { type = "button", button = "right", down = true },
        ];
        foreach (var message in messages) await phone.SendAsync(message);
        await phone.Socket.Socket.SendAsync("{nonsense"u8.ToArray(), WebSocketMessageType.Text, true, default);
        await phone.SendAsync(new { type = "ping", t = 1 });
        await phone.TextAsync("pong");
        string[] done =
        [
            "move 2560,1023", "button Left down", "button Left up", "wheel 0,-34", "key backspace x2", "text ciao mondo 👋",
            "key ctrl+shift+left", "key down x3", "button Right down",
        ];
        Assert.Equal(done, _input.Snapshot());
        phone.Socket.Socket.Abort();
        await Eventually.TrueAsync(() => _input.Snapshot().Length == done.Length + 1);
        Assert.Equal("button Right up", _input.Snapshot()[^1]);
        await Eventually.TrueAsync(() => _feeds.Last.IsClosed && _display.On == 0);
    }

    [Fact]
    public async Task The_last_phone_wins()
    {
        await using var first = await WatchAsync();
        await first.PictureAsync();
        await first.SendAsync(new { type = "button", button = "left", down = true });
        await using var other = await WatchAsync("screen=1");
        await using var second = await WatchAsync();
        Assert.Equal("Questo schermo è stato aperto da un altro dispositivo.", (await first.TextAsync("error")).GetProperty("message").GetString());
        await Assert.ThrowsAsync<InvalidOperationException>(() => first.TextAsync("error"));
        Assert.True((await second.PictureAsync()).IsKey);
        Assert.Equal("button Left up", _input.Snapshot()[^1]);
        await second.SendAsync(new { type = "ping", t = 1 });
        await second.TextAsync("pong");
        await other.SendAsync(new { type = "ping", t = 1 });
        await other.TextAsync("pong");
        Assert.Equal(3, _feeds.Count);
    }

    [Fact]
    public async Task Only_a_paired_phone_and_only_a_socket()
    {
        Assert.Equal(System.Net.HttpStatusCode.Unauthorized, (await _app.CreateClient().GetAsync("/ws/video")).StatusCode);
        using var phone = _app.CreateAuthorizedClient();
        Assert.Equal(System.Net.HttpStatusCode.BadRequest, (await phone.GetAsync("/ws/video")).StatusCode);
        Assert.DoesNotContain("device", await phone.GetStringAsync("/screens"));
    }
}
