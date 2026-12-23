namespace YnaLab.Bridge.Audio;

/// <summary>AAC-LC for the phone away from home: raw frames of 1024 samples, cut out of ffmpeg's output.</summary>
internal sealed class AacStream : AudioStream
{
    private const int QueueLength = 50; // more than one second

    /// <summary>When the sound ends, its last samples are still inside the encoder: this much silence pushes them out.</summary>
    private const int PushFrames = 4 * EncoderTimeline.FramesPerPacket;

    private static readonly TimeSpan EndOfSound = TimeSpan.FromMilliseconds(100);

    private readonly TimeProvider _time;
    private readonly SilenceClock _silence;
    private readonly SupervisedEncoder _encoder;
    private StereoBlock? _unpushed;

    public AacStream(PcmFormat source, IEncoderFactory encoders, Action<AudioStream, AudioUnavailableException> gaveUp, TimeProvider time, ILogger log)
        : base(AudioCodec.Aac, QueueLength, time)
    {
        _time = time;
        _silence = new SilenceClock(time, time.GetTimestamp());
        Format = new AudioFormat(AudioCodec.Aac, AudioFormat.CompressedRate(source.SampleRate), EncoderTimeline.FramesPerPacket);
        _encoder = new SupervisedEncoder(encoders, AudioCodec.Aac, source.SampleRate, Format.SampleRate, live: true,
            rate => new Output(this, rate), reason => gaveUp(this, reason), time, log);
    }

    /// <summary>Stays the same for the life of the stream: after a change of device ffmpeg converts the sample rate.</summary>
    protected override AudioFormat Format { get; }

    public override Task Ready => _encoder.Ready;

    protected override void OnArrival() => _silence.Newcomer();

    public override void Write(StereoBlock block)
    {
        _encoder.Write(new EncoderInput(block.Samples, block.SampleRate, block.CapturedAt, block.Lost));
        _silence.Sound(block.End);
        _unpushed = block;
    }

    public override void Tick(long now)
    {
        if (_unpushed is { } last && _silence.QuietFor(now) >= EndOfSound)
        {
            _encoder.Write(new EncoderInput(new float[PushFrames * 2], last.SampleRate, last.End, false));
            _unpushed = null;
        }
        if (_silence.Due(now) is not { } silence) return;
        var frames = (int)Math.Min(silence.Length.TotalSeconds * Format.SampleRate, ushort.MaxValue);
        Send(new AudioPacket(Format, frames, silence.From, false, true, ReadOnlyMemory<byte>.Empty));
    }

    public override void Dispose()
    {
        base.Dispose();
        _encoder.Dispose();
    }

    private sealed class Output(AacStream stream, int inputRate) : EncoderOutput
    {
        private readonly AdtsFramer _framer = new();
        private readonly EncoderTimeline _timeline = new(inputRate, stream.Format.SampleRate, stream._time.TimestampFrequency);

        public override void Fed(EncoderInput input) => _timeline.Fed(input.CapturedAt, input.Samples.Length / 2, input.Lost);

        public override void Bytes(ReadOnlyMemory<byte> encoded)
        {
            foreach (var frame in _framer.Push(encoded.Span))
            {
                var (capturedAt, lost) = _timeline.Next();
                stream.Send(new AudioPacket(stream.Format, EncoderTimeline.FramesPerPacket, capturedAt, lost, false, frame));
                stream._silence.Sent(stream._time.GetTimestamp());
            }
        }
    }
}
