using System.Diagnostics;
using System.IO.Hashing;
using Vortice.MediaFoundation;

namespace YnaLab.Bridge.Screen.Video;

public sealed class VideoFeeds(IScreens screens) : IVideoFeeds
{
    private static readonly Lazy<bool> Started = new(() =>
    {
        MediaFactory.MFStartup(false).CheckError();
        return true;
    });

    public IVideoFeed Open(ScreenInfo screen, string codec, int maxWidth, int bitrate, Action<EncodedPicture> onPicture)
    {
        if (codec == VideoFormat.Jpeg) return new JpegFeed(screens, screen, maxWidth, bitrate, onPicture);
        if (screen.Device is not { } device) throw new NotSupportedException("The monitor has no name.");
        _ = Started.Value;
        return new H264Feed(device, maxWidth, bitrate, onPicture);
    }
}

/// <summary>The graphics card copies the desktop, scales it and encodes it.</summary>
internal sealed class H264Feed : IVideoFeed
{
    private const int FramesPerSecond = 60;
    private readonly DesktopSource _source;
    private readonly H264Encoder _encoder;
    private bool _isReady;
    private long _at;
    private int _floor;

    public H264Feed(string device, int maxWidth, int bitrate, Action<EncodedPicture> onPicture)
    {
        _source = new DesktopSource(device, maxWidth);
        try
        {
            _encoder = new H264Encoder(_source.Device, _source.OutWidth, _source.OutHeight, FramesPerSecond, bitrate, (data, key, at) => onPicture(new(data, key, at)));
        }
        catch
        {
            _source.Dispose();
            throw;
        }
        Format = new(VideoFormat.H264, _source.Width, _source.Height, _source.OutWidth, _source.OutHeight);
    }

    public VideoFormat Format { get; }
    public int Passes => 5;
    public double Changed { get; private set; }
    public PointerShape? NewShape => _source.NewShape;

    public FeedStep Wait(int milliseconds)
    {
        if (_encoder.Failed) return FeedStep.Lost;
        var step = _source.Acquire(milliseconds, out var at);
        if (step == FeedStep.Picture)
        {
            if (_at == 0) _at = at;
            Changed = Math.Min(1, Changed + _source.Changed);
        }
        return step;
    }

    public bool IsReady() => _isReady = _isReady || _encoder.WaitReady(0);

    public void Encode(bool key, int floor)
    {
        if (key) _encoder.RequestKeyFrame();
        if (floor != _floor) _encoder.SetFloor(_floor = floor);
        _encoder.Encode(_source.Convert(), _at == 0 ? Stopwatch.GetTimestamp() : _at);
        _at = 0;
        Changed = 0;
        _isReady = false;
    }

    public void SetBitrate(int bitsPerSecond) => _encoder.SetBitrate(bitsPerSecond);

    public void Dispose()
    {
        _encoder.Dispose();
        _source.Dispose();
    }
}

/// <summary>Single pictures made by the processor: slower, but every PC and every phone can do it.</summary>
internal sealed class JpegFeed : IVideoFeed
{
    private static readonly TimeSpan Pause = TimeSpan.FromMilliseconds(80);
    private readonly IScreens _screens;
    private readonly ScreenInfo _screen;
    private readonly int _maxWidth;
    private readonly Action<EncodedPicture> _onPicture;
    private int _quality;
    private Frame _last;
    private ulong _hash;
    private bool _isFirst = true;
    private long _at = Stopwatch.GetTimestamp();

    public JpegFeed(IScreens screens, ScreenInfo screen, int maxWidth, int bitrate, Action<EncodedPicture> onPicture)
    {
        (_screens, _screen, _maxWidth, _onPicture) = (screens, screen, maxWidth, onPicture);
        SetBitrate(bitrate);
        _last = screens.Capture(screen.Index, false);
        _hash = XxHash64.HashToUInt64(_last.Bitmap);
        var (width, height) = JpegEncoder.ScaledSize(_last.Width, _last.Height, maxWidth);
        Format = new(VideoFormat.Jpeg, screen.Width, screen.Height, width, height);
    }

    public VideoFormat Format { get; }
    public int Passes => 0;
    public double Changed => 0;
    public PointerShape? NewShape => null;

    public FeedStep Wait(int milliseconds)
    {
        if (_isFirst)
        {
            _isFirst = false;
            return FeedStep.Picture;
        }
        var left = Pause - Stopwatch.GetElapsedTime(_at);
        if (left > TimeSpan.FromMilliseconds(milliseconds))
        {
            Thread.Sleep(milliseconds);
            return FeedStep.Nothing;
        }
        if (left > TimeSpan.Zero) Thread.Sleep(left);
        _at = Stopwatch.GetTimestamp();
        var frame = _screens.Capture(_screen.Index, false);
        if (frame.Width != _last.Width || frame.Height != _last.Height) return FeedStep.Lost;
        var hash = XxHash64.HashToUInt64(frame.Bitmap);
        if (hash == _hash) return FeedStep.Nothing;
        (_last, _hash) = (frame, hash);
        return FeedStep.Picture;
    }

    public bool IsReady() => true;

    public void Encode(bool key, int floor) => _onPicture(new(JpegEncoder.Encode(_last, _quality, _maxWidth), true, _at));

    public void SetBitrate(int bitsPerSecond) => _quality = bitsPerSecond switch { >= 6_000_000 => 75, >= 3_000_000 => 60, >= 1_000_000 => 45, _ => 35 };

    public void Dispose() { }
}
