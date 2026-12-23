using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO.Hashing;
using System.Net.WebSockets;
using System.Text.Json;
using System.Threading.Channels;

namespace YnaLab.Bridge.Screen.Video;

/// <summary>What a session needs from the PC.</summary>
public sealed record VideoTools(IScreens Screens, IVideoFeeds Feeds, IDesktop Desktop, IInputInjector Input, ILogger Log)
{
    /// <summary>An encoder that takes a picture and gives nothing back for this long is broken.</summary>
    public TimeSpan EncoderPatience { get; init; } = TimeSpan.FromSeconds(3);

    /// <summary>The graphics card shows nothing of a monitor that is off. It has this long to wake up.</summary>
    public TimeSpan MonitorPatience { get; init; } = TimeSpan.FromSeconds(4);
}

/// <summary>
/// One phone that watches one monitor. A thread follows the monitor, a task writes to the phone, another reads it.
/// When the phone is late pictures are skipped before the encoder, so the next one is always good.
/// </summary>
public sealed class VideoSession(WebSocket socket, int screen, string codec, RateController rate, VideoTools tools)
{
    private const int HeaderSize = 16, PassesAfterLight = 10, LongestMessage = 64 * 1024, FailuresBeforeJpeg = 4;
    private const double BetweenPictures = 15, BetweenPointers = 15, BetweenPasses = 60, BetweenQuickPasses = 25, BetweenChecks = 500, SizeSettles = 4000, NoAnswer = 10_000;

    private readonly Channel<(ReadOnlyMemory<byte> Data, bool IsText)> _out =
        Channel.CreateUnbounded<(ReadOnlyMemory<byte>, bool)>(new() { SingleReader = true });
    private readonly ConcurrentDictionary<uint, (long At, int Bytes, bool IsKey)> _onTheWay = new();
    private readonly Dictionary<ulong, int> _shapes = [];
    private readonly CancellationTokenSource _over = new();
    private readonly TaskCompletionSource _left = new(TaskCreationOptions.RunContinuationsAsynchronously), _ended = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly VideoInput _hand = new(tools.Input);
    private string _codec = codec;
    private string? _state;
    private volatile bool _wantsKey, _hasNewRate;
    private long _lastUnit;
    private uint _number;
    private ushort _epoch;

    private static double Since(long ticks) => Stopwatch.GetElapsedTime(ticks).TotalMilliseconds;
    private static double Milliseconds(long ticks) => ticks * 1000.0 / Stopwatch.Frequency;

    private void Tell(object message) => _out.Writer.TryWrite((JsonSerializer.SerializeToUtf8Bytes(message, JsonSerializerOptions.Web), true));

    /// <summary>Another phone wants this monitor. Comes back when it is free.</summary>
    public async Task LeaveAsync()
    {
        _left.TrySetResult();
        await _ended.Task;
    }

    public async Task RunAsync(CancellationToken aborted)
    {
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(aborted, _over.Token);
        var ct = linked.Token;
        Thread? eye = null;
        try
        {
            if (_left.Task.IsCompleted) return;
            eye = new Thread(() => Watch(ct)) { IsBackground = true, Name = "screen-video", Priority = ThreadPriority.AboveNormal };
            eye.Start();
            var reading = ReadAsync(ct);
            var writing = WriteAsync(ct);
            if (await Task.WhenAny(reading, writing, _left.Task) == _left.Task)
            {
                Tell(new { type = "error", message = "Questo schermo è stato aperto da un altro dispositivo." });
                _out.Writer.TryComplete();
                await Task.WhenAny(writing, Task.Delay(1000, CancellationToken.None));
            }
            await CloseAsync();
            _over.Cancel();
            await Task.WhenAll(reading, writing);
        }
        finally
        {
            _over.Cancel();
            _hand.LetGo();
            eye?.Join(5000);
            _ended.TrySetResult();
        }
    }

    private async Task CloseAsync()
    {
        if (socket.State is not (WebSocketState.Open or WebSocketState.CloseReceived)) return;
        using var limit = new CancellationTokenSource(1000);
        try { await socket.CloseOutputAsync(WebSocketCloseStatus.NormalClosure, "bye", limit.Token); }
        catch (Exception e) when (e is WebSocketException or OperationCanceledException or InvalidOperationException) { }
    }

    private async Task WriteAsync(CancellationToken ct)
    {
        try
        {
            await foreach (var (data, isText) in _out.Reader.ReadAllAsync(ct))
                await socket.SendAsync(data, isText ? WebSocketMessageType.Text : WebSocketMessageType.Binary, true, ct);
        }
        catch (Exception e) when (e is WebSocketException or OperationCanceledException or ObjectDisposedException or IOException) { }
    }

    // From the phone

    private async Task ReadAsync(CancellationToken ct)
    {
        var buffer = new byte[LongestMessage];
        var length = 0;
        var isTooLong = false;
        while (true)
        {
            ValueWebSocketReceiveResult result;
            try { result = await socket.ReceiveAsync(buffer.AsMemory(length), ct); }
            catch (Exception e) when (e is WebSocketException or OperationCanceledException or ObjectDisposedException or IOException) { return; }
            if (result.MessageType == WebSocketMessageType.Close) return;
            length += result.Count;
            if (!result.EndOfMessage)
            {
                if (length == buffer.Length) (length, isTooLong) = (0, true);
                continue;
            }
            if (!isTooLong) Receive(buffer.AsMemory(0, length));
            (length, isTooLong) = (0, false);
        }
    }

    private void Receive(ReadOnlyMemory<byte> message)
    {
        try
        {
            using var doc = JsonDocument.Parse(message);
            var m = doc.RootElement;
            switch (m.GetProperty("type").GetString())
            {
                case "ack": Arrived(m.GetProperty("seq").GetUInt32()); break;
                case "refresh": Refresh(); break;
                case "ping":
                    Tell(new { type = "pong", t = m.GetProperty("t").GetDouble(), kbps = rate.Bitrate / 1000, rtt = Math.Round(rate.RttMs), queue = Math.Round(rate.QueueMs) });
                    break;
                default: _hand.Handle(m); break;
            }
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or KeyNotFoundException or FormatException or ArgumentException)
        {
            tools.Log.LogInformation("Ignored video message: {Message}", e.Message);
        }
    }

    private void Arrived(uint number)
    {
        if (!_onTheWay.TryRemove(number, out var sent)) return;
        foreach (var older in _onTheWay.Keys) if (older < number) _onTheWay.TryRemove(older, out _);
        if (rate.OnAck(Milliseconds(Stopwatch.GetTimestamp()), Since(sent.At), sent.Bytes, sent.IsKey)) _hasNewRate = true;
    }

    /// <summary>The phone lost the thread: whatever it has not confirmed, it never will.</summary>
    private void Refresh()
    {
        _onTheWay.Clear();
        _wantsKey = true;
    }

    // To the phone

    private void Watch(CancellationToken ct)
    {
        var failures = 0;
        while (!ct.IsCancellationRequested)
        {
            try
            {
                if (!tools.Desktop.IsUsable()) Enter("locked");
                else if (tools.Screens.List().FirstOrDefault(s => s.Index == screen) is not { } monitor) Enter("missing");
                else
                {
                    var (before, codec) = (_number, _codec);
                    Show(monitor, ct);
                    if (_number != before) failures = 0;
                    if (_number != before || _codec != codec) continue;
                    // Gone before the first picture: the same as one that does not start.
                    if (++failures >= FailuresBeforeJpeg && _codec != VideoFormat.Jpeg) UseJpeg("it stops at once");
                }
            }
            catch (NotSupportedException e) when (_codec != VideoFormat.Jpeg)
            {
                UseJpeg(e.Message);
                continue;
            }
            // An exception that leaves a thread ends the whole program.
            catch (Exception e)
            {
                var isLocked = !tools.Desktop.IsUsable();
                Enter(isLocked ? "locked" : "retry");
                if (!isLocked && failures++ == 0) tools.Log.LogWarning(e, "The video of monitor {Screen} stopped", screen);
                if (failures >= FailuresBeforeJpeg && _codec != VideoFormat.Jpeg) UseJpeg("it does not start");
            }
            ct.WaitHandle.WaitOne(TimeSpan.FromMilliseconds(BetweenChecks));
        }
    }

    private void UseJpeg(string reason)
    {
        tools.Log.LogWarning("No H.264 for monitor {Screen}, single pictures instead: {Reason}", screen, reason);
        _codec = VideoFormat.Jpeg;
    }

    private void Enter(string state)
    {
        if (_state == state) return;
        _state = state;
        Tell(new { type = "state", state });
    }

    /// <summary>From one opening of the monitor until it changes.</summary>
    private void Show(ScreenInfo monitor, CancellationToken ct)
    {
        var width = rate.Width(monitor.Width);
        var epoch = ++_epoch;
        _onTheWay.Clear();
        _hand.Monitor = monitor;
        using var feed = tools.Feeds.Open(monitor, _codec, width, rate.Bitrate, picture => Send(epoch, picture));
        var f = feed.Format;
        Tell(new { type = "video", epoch, codec = f.Codec, x = monitor.X, y = monitor.Y, width = f.Width, height = f.Height, videoWidth = f.VideoWidth, videoHeight = f.VideoHeight });
        Enter(tools.Desktop.IsAdministratorInFront() ? "elevated" : "ok");

        _wantsKey = true;
        _hasNewRate = false;
        long opened = Stopwatch.GetTimestamp(), encoded = 0, checkedAt = opened, wrongSize = 0, pointed = 0;
        (int, int, bool)? pointer = null;
        bool isNew = false, isOn = false, isLight = false;
        var passes = 0;
        var look = new Lightness();
        _lastUnit = opened;
        while (!ct.IsCancellationRequested)
        {
            switch (feed.Wait(isNew || passes > 0 ? 4 : 16))
            {
                case FeedStep.Lost: return;
                case FeedStep.Picture: (isNew, isOn, passes) = (true, true, isLight ? PassesAfterLight : feed.Passes); break;
            }
            if (feed.NewShape is { } shape) Tell(shape);
            if (Since(pointed) >= BetweenPointers)
            {
                pointed = Stopwatch.GetTimestamp();
                var (x, y, showing) = tools.Desktop.Pointer();
                (int X, int Y, bool Showing) now = (x - monitor.X, y - monitor.Y, showing && x >= monitor.X && y >= monitor.Y && x < monitor.X + monitor.Width && y < monitor.Y + monitor.Height);
                if (pointer != now) Tell(new { type = "cursor", x = now.X, y = now.Y, visible = now.Showing });
                pointer = now;
            }
            if (Since(checkedAt) >= BetweenChecks)
            {
                checkedAt = Stopwatch.GetTimestamp();
                if (!tools.Desktop.IsUsable() || !tools.Screens.List().Contains(monitor)) return;
                Enter(tools.Desktop.IsAdministratorInFront() ? "elevated" : "ok");
                if (_onTheWay.Values.Any(s => Since(s.At) > NoAnswer)) Refresh();
            }
            if (_hasNewRate)
            {
                _hasNewRate = false;
                feed.SetBitrate(rate.Bitrate);
            }
            if (rate.Width(monitor.Width) == width) wrongSize = 0;
            else if (wrongSize == 0) wrongSize = Stopwatch.GetTimestamp();
            else if (Since(wrongSize) > SizeSettles) return; // again, at the other size

            if (!isOn)
            {
                // Before the first picture there is only black.
                if (Since(opened) < tools.MonitorPatience.TotalMilliseconds) continue;
                UseJpeg("the monitor stays off");
                return;
            }
            var isSharper = !isNew && passes > 0 && Since(encoded) > (isLight ? BetweenQuickPasses : BetweenPasses);
            if (!(isNew || _wantsKey || isSharper) || Since(encoded) < BetweenPictures || _onTheWay.Count >= rate.MaxInFlight) continue;
            if (!feed.IsReady())
            {
                if (encoded <= Volatile.Read(ref _lastUnit) || Since(encoded) < tools.EncoderPatience.TotalMilliseconds) continue;
                UseJpeg("the encoder gives nothing back");
                return;
            }
            var key = _wantsKey;
            _wantsKey = false;
            if (!isNew) passes--;
            isNew = false;
            encoded = Stopwatch.GetTimestamp();
            var floor = f.Codec == VideoFormat.H264 ? look.Floor(Milliseconds(encoded), feed.Changed, key, f.VideoWidth * f.VideoHeight, rate.LinkBps) : 0;
            if (floor > 0) (isLight, passes) = (true, PassesAfterLight);
            else if (passes == 0) isLight = false;
            feed.Encode(key, floor);
        }
    }

    /// <summary>Programs go back and forth between a few pointers: each picture travels once.</summary>
    private void Tell(PointerShape shape)
    {
        var hash = XxHash3.HashToUInt64(shape.Rgba, shape.HotX * 1000 + shape.HotY);
        if (_shapes.TryGetValue(hash, out var id))
        {
            Tell(new { type = "cursorShape", id });
            return;
        }
        _shapes[hash] = id = _shapes.Count + 1;
        Tell(new { type = "cursorShape", id, w = shape.Width, h = shape.Height, hotX = shape.HotX, hotY = shape.HotY, rgba = Convert.ToBase64String(shape.Rgba) });
    }

    private void Send(ushort epoch, EncodedPicture picture)
    {
        var number = ++_number;
        var message = new byte[HeaderSize + picture.Data.Length];
        message[0] = _codec == VideoFormat.Jpeg ? (byte)2 : (byte)1;
        message[1] = picture.IsKey ? (byte)1 : (byte)0;
        BinaryPrimitives.WriteUInt16LittleEndian(message.AsSpan(2), epoch);
        BinaryPrimitives.WriteUInt32LittleEndian(message.AsSpan(4), number);
        BinaryPrimitives.WriteInt64LittleEndian(message.AsSpan(8), picture.At / (Stopwatch.Frequency / 1_000_000));
        picture.Data.Span.CopyTo(message.AsSpan(HeaderSize));
        Volatile.Write(ref _lastUnit, Stopwatch.GetTimestamp());
        _onTheWay[number] = (Stopwatch.GetTimestamp(), message.Length, picture.IsKey && _codec == VideoFormat.H264);
        _out.Writer.TryWrite((message, false));
    }
}
