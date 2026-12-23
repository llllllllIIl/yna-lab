using Vortice.Direct3D;
using Vortice.Direct3D11;
using Vortice.DXGI;
using Vortice.Mathematics;

namespace YnaLab.Bridge.Screen.Video;

/// <summary>One monitor through DXGI Desktop Duplication, made into NV12 pictures without leaving the graphics card.</summary>
public sealed class DesktopSource : IDisposable
{
    private const int Buffers = 4;
    public readonly ID3D11Device Device;
    private readonly ID3D11DeviceContext _ctx;
    private readonly ID3D11VideoDevice _vdev;
    private readonly ID3D11VideoContext1 _vctx;
    private readonly IDXGIOutputDuplication _dup;
    private readonly ID3D11VideoProcessorEnumerator _enum;
    private readonly ID3D11VideoProcessor _vp;
    private readonly ID3D11Texture2D _desktop;
    private readonly ID3D11VideoProcessorInputView _in;
    private readonly (ID3D11Texture2D Tex, ID3D11VideoProcessorOutputView View)[] _out;
    private int _next;
    private bool _first = true;

    /// <summary>The pointer, when it has just changed.</summary>
    public PointerShape? NewShape { get; private set; }
    /// <summary>How much of the monitor the last picture changed, from 0 to 1.</summary>
    public double Changed { get; private set; }
    public int Width { get; }
    public int Height { get; }
    public int OutWidth { get; }
    public int OutHeight { get; }

    /// <param name="deviceName">From GetMonitorInfo, such as \\.\DISPLAY1. The numbers of DXGI are in another order.</param>
    public DesktopSource(string deviceName, int maxWidth)
    {
        using var factory = DXGI.CreateDXGIFactory1<IDXGIFactory1>();
        IDXGIAdapter1? adapter = null; IDXGIOutput? output = null;
        for (uint a = 0; output is null && factory.EnumAdapters1(a, out var ad).Success; a++)
        {
            for (uint o = 0; ad!.EnumOutputs(o, out var op).Success; o++)
            {
                if (op!.Description.DeviceName.Equals(deviceName, StringComparison.OrdinalIgnoreCase)) { output = op; adapter = ad; break; }
                op.Dispose();
            }
            if (output is null) ad.Dispose();
        }
        if (output is null) throw new InvalidOperationException("The graphics cards do not have this monitor.");
        using var card = adapter!;
        using var monitor = output;
        // A turned monitor arrives lying down: the single pictures already know how to do it.
        if (monitor.Description.Rotation is not (ModeRotation.Identity or ModeRotation.Unspecified)) throw new NotSupportedException("The monitor is turned.");
        D3D11.D3D11CreateDevice(card, DriverType.Unknown, DeviceCreationFlags.BgraSupport | DeviceCreationFlags.VideoSupport,
            [FeatureLevel.Level_11_1, FeatureLevel.Level_11_0], out Device!, out _ctx!).CheckError();
        using (var mt = Device.QueryInterface<ID3D11Multithread>()) mt.SetMultithreadProtected(true);
        try
        {
            using (var o1 = monitor.QueryInterface<IDXGIOutput1>())
                _dup = o1.DuplicateOutput(Device); // refused on the secure desktop, and when four programs already do it
            Width = (int)_dup.Description.ModeDescription.Width;
            Height = (int)_dup.Description.ModeDescription.Height;

            OutWidth = Math.Min(Width, maxWidth) & ~1;
            OutHeight = (int)Math.Round(Height * (double)OutWidth / Width) & ~1;

            _desktop = Device.CreateTexture2D(new Texture2DDescription(Format.B8G8R8A8_UNorm, (uint)Width, (uint)Height, 1, 1, BindFlags.ShaderResource | BindFlags.RenderTarget));
            _vdev = Device.QueryInterface<ID3D11VideoDevice>();
            _vctx = _ctx.QueryInterface<ID3D11VideoContext1>();
            _enum = _vdev.CreateVideoProcessorEnumerator(new VideoProcessorContentDescription
            {
                InputFrameFormat = VideoFrameFormat.Progressive, InputFrameRate = new Rational(60, 1), InputWidth = (uint)Width, InputHeight = (uint)Height,
                OutputFrameRate = new Rational(60, 1), OutputWidth = (uint)OutWidth, OutputHeight = (uint)OutHeight, Usage = VideoUsage.OptimalQuality,
            });
            _vp = _vdev.CreateVideoProcessor(_enum, 0);
            _vctx.VideoProcessorSetStreamFrameFormat(_vp, 0, VideoFrameFormat.Progressive);
            _vctx.VideoProcessorSetStreamAutoProcessingMode(_vp, 0, false); // no "improvements" of the driver
            _vctx.VideoProcessorSetStreamColorSpace1(_vp, 0, ColorSpaceType.RgbFullG22NoneP709);
            _vctx.VideoProcessorSetOutputColorSpace1(_vp, ColorSpaceType.YcbcrStudioG22LeftP709);
            _in = _vdev.CreateVideoProcessorInputView(_desktop, _enum, new VideoProcessorInputViewDescription { ViewDimension = VideoProcessorInputViewDimension.Texture2D });
            _out = Enumerable.Range(0, Buffers).Select(_ =>
            {
                var t = Device.CreateTexture2D(new Texture2DDescription(Format.NV12, (uint)OutWidth, (uint)OutHeight, 1, 1, BindFlags.RenderTarget | BindFlags.VideoEncoder));
                return (t, _vdev.CreateVideoProcessorOutputView(t, _enum, new VideoProcessorOutputViewDescription { ViewDimension = VideoProcessorOutputViewDimension.Texture2D }));
            }).ToArray();
        }
        catch
        {
            Dispose(); // this is tried twice a second while the PC is locked: nothing may stay behind
            throw;
        }
    }

    /// <summary>Waits for a change of the picture. at: when it was shown, in ticks of the Stopwatch.</summary>
    public FeedStep Acquire(int timeoutMs, out long at)
    {
        NewShape = null;
        at = 0;
        var r = _dup.AcquireNextFrame((uint)timeoutMs, out var info, out var resource);
        if (r == Vortice.DXGI.ResultCode.WaitTimeout) return FeedStep.Nothing;
        if (r.Failure) return FeedStep.Lost; // locked, a confirmation of Windows, another size, a game at full screen
        using (resource)
        {
            // The first frame always holds the whole desktop, even when nothing has moved for hours.
            var changed = info.LastPresentTime != 0 || _first;
            Changed = _first ? 1 : changed ? Dirty(info.TotalMetadataBufferSize) : 0;
            _first = false;
            at = info.LastPresentTime != 0 ? info.LastPresentTime : System.Diagnostics.Stopwatch.GetTimestamp();
            if (info.PointerShapeBufferSize > 0) NewShape = PointerShape.Read(_dup, info.PointerShapeBufferSize);
            if (changed) using (var tex = resource!.QueryInterface<ID3D11Texture2D>()) _ctx.CopyResource(_desktop, tex);
            _dup.ReleaseFrame();
            return changed ? FeedStep.Picture : FeedStep.Nothing;
        }
    }

    /// <summary>What was only moved does not count: the encoder moves it too.</summary>
    private double Dirty(uint size)
    {
        if (size == 0) return 0;
        var places = new Vortice.RawRect[size / 16 + 1];
        if (_dup.GetFrameDirtyRects((uint)places.Length * 16, places, out var used).Failure) return 0;
        double area = 0;
        foreach (var p in places.AsSpan(0, (int)used / 16)) area += (double)(p.Right - p.Left) * (p.Bottom - p.Top);
        return Math.Min(1, area / ((double)Width * Height));
    }

    /// <summary>The last picture, in the size and colours of the encoder.</summary>
    public ID3D11Texture2D Convert()
    {
        var (tex, view) = _out[_next = (_next + 1) % _out.Length];
        _vctx.VideoProcessorBlt(_vp, view, 0, [new VideoProcessorStream { Enable = true, InputSurface = _in }]).CheckError();
        return tex;
    }

    public void Dispose()
    {
        foreach (var (picture, view) in _out ?? [])
        {
            view.Dispose();
            picture.Dispose();
        }
        foreach (IDisposable? thing in new IDisposable?[] { _in, _vp, _enum, _desktop, _vctx, _vdev, _dup, _ctx, Device }) thing?.Dispose();
    }
}
