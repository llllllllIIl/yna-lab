namespace YnaLab.Bridge.Audio;

/// <summary>Packets of 20 ms of 16-bit samples: no encoder, nothing to wait for.</summary>
internal sealed class Pcm16Stream : AudioStream
{
    private const int QueueLength = 50; // one second

    /// <summary>After this long without a block, the samples that do not fill a packet leave as they are.</summary>
    private static readonly TimeSpan EndOfSound = TimeSpan.FromMilliseconds(50);

    private readonly TimeProvider _time;
    private readonly SilenceClock _silence;
    private volatile AudioFormat _format;
    private PcmCutter _cutter;
    private long _soundEnd;
    private bool _lost;

    public Pcm16Stream(PcmFormat source, TimeProvider time) : base(AudioCodec.Pcm16, QueueLength, time)
    {
        _time = time;
        _silence = new SilenceClock(time, time.GetTimestamp());
        _cutter = new PcmCutter(source.SampleRate, time.TimestampFrequency);
        _format = FormatFor(source.SampleRate);
    }

    protected override AudioFormat Format => _format;

    private static AudioFormat FormatFor(int sampleRate) => new(AudioCodec.Pcm16, sampleRate, PcmCutter.FramesPerPacket(sampleRate));

    protected override void OnArrival() => _silence.Newcomer();

    public override void Write(StereoBlock block)
    {
        // Samples from before a hole, a pause or another device must not end up in the same packet as the new ones.
        if (block.Lost || block.SampleRate != _cutter.SampleRate || _time.GetElapsedTime(_soundEnd, block.CapturedAt) >= EndOfSound) Flush();
        _lost |= block.Lost;
        if (block.SampleRate != _cutter.SampleRate)
        {
            _cutter = new PcmCutter(block.SampleRate, _time.TimestampFrequency);
            _format = FormatFor(block.SampleRate);
        }
        foreach (var cut in _cutter.Add(block.Samples, block.CapturedAt)) Send(cut);
        _soundEnd = block.End;
        _silence.Sound(block.End);
        _silence.Sent(block.End);
    }

    public override void Tick(long now)
    {
        if (_silence.QuietFor(now) >= EndOfSound) Flush();
        if (_silence.Due(now) is not { } silence) return;
        var frames = (int)Math.Min(silence.Length.TotalSeconds * _format.SampleRate, ushort.MaxValue);
        Send(new AudioPacket(_format, frames, silence.From, false, true, ReadOnlyMemory<byte>.Empty));
    }

    private void Flush()
    {
        if (_cutter.Flush() is { } rest) Send(rest);
    }

    private void Send(PcmCutter.Cut cut)
    {
        Send(new AudioPacket(_format, cut.Frames, cut.CapturedAt, _lost, false, cut.Payload));
        _lost = false;
    }
}
