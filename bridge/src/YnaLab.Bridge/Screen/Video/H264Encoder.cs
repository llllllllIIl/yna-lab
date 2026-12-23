using System.Diagnostics;
using SharpGen.Runtime;
using Vortice.Direct3D11;
using Vortice.MediaFoundation;

namespace YnaLab.Bridge.Screen.Video;

/// <summary>
/// The H.264 encoder of the graphics card (Media Foundation: AMD, NVIDIA or Intel). NV12 textures go in, Annex B units come out,
/// one for each picture and in the same order. Key pictures only on request.
/// </summary>
public sealed class H264Encoder : IDisposable
{
    private static readonly Guid D3D11Texture2DId = new("6f15aaf2-d208-4e89-9ab4-489535d34f9c");
    private readonly IMFTransform _mft;
    private readonly IMFMediaEventGenerator _events;
    private readonly IMFDXGIDeviceManager _manager;
    private readonly CodecApi? _api;
    private readonly Thread _thread;
    private readonly SemaphoreSlim _need = new(0);
    private readonly Action<ReadOnlyMemory<byte>, bool, long> _onUnit;
    private volatile bool _stop, _failed;

    /// <summary>The driver restarted or the card is gone: a new one is needed.</summary>
    public bool Failed => _failed;

    public H264Encoder(ID3D11Device device, int width, int height, int fps, int bitrate, Action<ReadOnlyMemory<byte>, bool, long> onUnit)
    {
        _onUnit = onUnit;
        var info = new RegisterTypeInfo { GuidMajorType = MediaTypeGuids.Video, GuidSubtype = VideoFormatGuids.H264 };
        using var found = MediaFactory.MFTEnumEx(TransformCategoryGuids.VideoEncoder, (uint)(EnumFlag.EnumFlagHardware | EnumFlag.EnumFlagSortandfilter), null, info);
        var activate = found.FirstOrDefault() ?? throw new NotSupportedException("The graphics card has no H.264 encoder.");
        _mft = activate.ActivateObject<IMFTransform>();
        try
        {
            _mft.Attributes.Set(TransformAttributeKeys.TransformAsyncUnlock, 1u);
            _mft.Attributes.Set(CodecApi.LowLatency, 1u); // MF_LOW_LATENCY

            _manager = MediaFactory.MFCreateDXGIDeviceManager();
            _manager.ResetDevice(device).CheckError();
            _mft.ProcessMessage(TMessageType.MessageSetD3DManager, (nuint)(nint)_manager.NativePointer);

            _api = CodecApi.From(_mft);
            // Before the output type, or they do not count. A card that refuses one of them still works without it.
            _api?.Set(CodecApi.RateControlMode, 1u); // free: a still page costs nothing, a film takes what it needs
            SetBitrate(bitrate);
            _api?.Set(CodecApi.GopSize, 0xFFFFFFFFu);
            _api?.Set(CodecApi.BPictures, 0u);
            _api?.Set(CodecApi.LowLatency, true);
            _api?.Set(CodecApi.Scenario, 1u); // a remote desktop

            using (var o = MediaFactory.MFCreateMediaType())
            {
                o.Set(MediaTypeAttributeKeys.MajorType, MediaTypeGuids.Video);
                o.Set(MediaTypeAttributeKeys.Subtype, VideoFormatGuids.H264);
                o.Set(MediaTypeAttributeKeys.AvgBitrate, (uint)bitrate);
                Common(o, width, height, fps);
                o.Set(MediaTypeAttributeKeys.Mpeg2Profile, 100u); // High
                _mft.SetOutputType(0, o, 0);
            }
            using (var i = MediaFactory.MFCreateMediaType())
            {
                i.Set(MediaTypeAttributeKeys.MajorType, MediaTypeGuids.Video);
                i.Set(MediaTypeAttributeKeys.Subtype, VideoFormatGuids.NV12);
                Common(i, width, height, fps);
                _mft.SetInputType(0, i, 0);
            }

            _events = _mft.QueryInterface<IMFMediaEventGenerator>();
            _mft.ProcessMessage(TMessageType.MessageNotifyBeginStreaming, 0);
            _mft.ProcessMessage(TMessageType.MessageNotifyStartOfStream, 0);
            _thread = new Thread(Loop) { IsBackground = true, Name = "h264-events", Priority = ThreadPriority.Highest };
            _thread.Start();
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    private static void Common(IMFMediaType t, int w, int h, int fps)
    {
        t.Set(MediaTypeAttributeKeys.FrameSize, ((ulong)w << 32) | (uint)h);
        t.Set(MediaTypeAttributeKeys.FrameRate, ((ulong)fps << 32) | 1u);
        t.Set(MediaTypeAttributeKeys.PixelAspectRatio, (1UL << 32) | 1u);
        t.Set(MediaTypeAttributeKeys.InterlaceMode, 2u); // progressive
        t.Set(MediaTypeAttributeKeys.YuvMatrix, 1u);          // BT.709
        t.Set(MediaTypeAttributeKeys.VideoPrimaries, 2u);     // BT.709
        t.Set(MediaTypeAttributeKeys.TransferFunction, 5u);   // BT.709
        t.Set(MediaTypeAttributeKeys.VideoNominalRange, 2u);  // 16..235
    }

    /// <summary>True when the encoder accepts another picture within the time given.</summary>
    public bool WaitReady(int ms) => _need.Wait(ms);

    public void SetBitrate(int bps)
    {
        _api?.Set(CodecApi.MaxBitRate, (uint)(bps * 3 / 2));
        _api?.Set(CodecApi.MeanBitRate, (uint)bps);
    }

    /// <summary>The finest quantizer allowed from the next picture on; 0 frees it. A card that does not know this ignores it.</summary>
    public void SetFloor(int quantizer) => _api?.Set(CodecApi.MinQp, (uint)quantizer);

    public void RequestKeyFrame() => _api?.Set(CodecApi.ForceKeyFrame, 1u);

    /// <summary>Call only after WaitReady returned true. tag comes back with the encoded unit.</summary>
    public void Encode(ID3D11Texture2D nv12, long tag)
    {
        using var buffer = MediaFactory.MFCreateDXGISurfaceBuffer(D3D11Texture2DId, nv12, 0, false);
        using (var b2 = buffer.QueryInterface<IMF2DBuffer>()) buffer.CurrentLength = b2.ContiguousLength;
        using var sample = MediaFactory.MFCreateSample();
        sample.AddBuffer(buffer);
        sample.SampleTime = tag;      // 100 ns units; monotonically increasing
        sample.SampleDuration = 166667;
        _mft.ProcessInput(0, sample, 0);
    }

    private void Loop()
    {
        try
        {
            while (!_stop)
            {
                using var e = _events.GetEvent(0); // blocks
                switch (e.EventType)
                {
                    case MediaEventTypes.TransformNeedInput: _need.Release(); break;
                    case MediaEventTypes.TransformHaveOutput: Pull(); break;
                    case MediaEventTypes.Error: _failed = true; return;
                }
            }
        }
        // An exception that leaves a plain thread ends the whole bridge, so everything stops here.
        catch (Exception) { _failed = !_stop; }
    }

    private void Pull()
    {
        var data = new OutputDataBuffer { StreamID = 0 };
        var r = _mft.ProcessOutput(ProcessOutputFlags.None, 1, ref data, out _);
        if (r.Failure || data.Sample is null) return;
        using var sample = data.Sample;
        data.Events?.Dispose();
        using var buffer = sample.ConvertToContiguousBuffer();
        buffer.Lock(out var p, out _, out var len);
        var bytes = new byte[len];
        System.Runtime.InteropServices.Marshal.Copy(p, bytes, 0, len);
        buffer.Unlock();
        var key = false;
        try { key = sample.GetUInt32(SampleAttributeKeys.CleanPoint) != 0; } catch (SharpGenException) { }
        _onUnit(AnnexB.Strip(bytes), key, sample.SampleTime);
    }

    public void Dispose()
    {
        _stop = true;
        try { _mft.ProcessMessage(TMessageType.MessageNotifyEndOfStream, 0); _mft.ProcessMessage(TMessageType.MessageNotifyEndStreaming, 0); } catch (SharpGenException) { }
        using (var shut = _mft.QueryInterfaceOrNull<IMFShutdown>()) { try { shut?.Shutdown(); } catch (SharpGenException) { } }
        _thread?.Join(1000);
        _api?.Dispose();
        _events?.Dispose();
        _mft.Dispose();
        _manager?.Dispose();
    }
}
