using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Audio;

/// <summary>
/// The endless MP3 of app 1.0: equalized here, and never quiet, because the player of the phone gives up on a
/// stream that stops.
/// </summary>
internal sealed class Mp3Stream : AudioStream
{
    private const int QueueLength = 64;

    /// <summary>Smaller differences are only the imprecision of the clocks.</summary>
    private static readonly TimeSpan SmallestGap = TimeSpan.FromMilliseconds(20), LargestGap = TimeSpan.FromSeconds(1);

    private readonly TimeProvider _time;
    private readonly EqState _eq;
    private readonly SupervisedEncoder _encoder;
    private SmoothEqualizer _equalizer;
    private SilenceFiller _filler;
    private int _sampleRate, _eqVersion;
    private long _fedUntil;

    public Mp3Stream(PcmFormat source, IEncoderFactory encoders, EqState eq, Action<AudioStream, AudioUnavailableException> gaveUp, TimeProvider time, ILogger log)
        : base(AudioCodec.Mp3, QueueLength, time)
    {
        (_time, _eq) = (time, eq);
        (_equalizer, _filler) = PrepareFor(source.SampleRate);
        _fedUntil = time.GetTimestamp();
        Format = new AudioFormat(AudioCodec.Mp3, AudioFormat.CompressedRate(source.SampleRate), 0);
        _encoder = new SupervisedEncoder(encoders, AudioCodec.Mp3, source.SampleRate, Format.SampleRate, live: false,
            _ => new Output(this), reason => gaveUp(this, reason), time, log);
    }

    protected override AudioFormat Format { get; }

    public override Task Ready => _encoder.Ready;

    private (SmoothEqualizer, SilenceFiller) PrepareFor(int sampleRate)
    {
        _sampleRate = sampleRate;
        _eqVersion = _eq.Version;
        return (new SmoothEqualizer(sampleRate, 2, _eq.Current.GainsDb), new SilenceFiller(sampleRate, 2));
    }

    public override void Write(StereoBlock block)
    {
        if (block.SampleRate != _sampleRate) (_equalizer, _filler) = PrepareFor(block.SampleRate);
        if (_eqVersion != _eq.Version)
        {
            _eqVersion = _eq.Version;
            _equalizer.SetTarget(_eq.Current.GainsDb);
        }

        // The sound starts again between two ticks: without the missing piece the player's buffer would shrink at every pause.
        var gap = _time.GetElapsedTime(_fedUntil, block.CapturedAt);
        if (gap > SmallestGap) Feed(new float[(int)(Math.Min(gap.TotalSeconds, LargestGap.TotalSeconds) * _sampleRate) * 2]);

        Feed((float[])block.Samples.Clone());
        _fedUntil = Math.Max(_fedUntil, block.End);
    }

    public override void Tick(long now)
    {
        var silence = _filler.Fill(_time.GetElapsedTime(_fedUntil, now));
        if (silence.Length == 0) return;
        Feed(MemoryMarshal.Cast<byte, float>(silence).ToArray());
        _fedUntil = now;
    }

    private void Feed(float[] samples)
    {
        _equalizer.Process(samples);
        _encoder.Write(new EncoderInput(samples, _sampleRate, 0, false));
    }

    public override void Dispose()
    {
        base.Dispose();
        _encoder.Dispose();
    }

    private sealed class Output(Mp3Stream stream) : EncoderOutput
    {
        public override void Bytes(ReadOnlyMemory<byte> encoded) =>
            stream.Send(new AudioPacket(stream.Format, 0, 0, false, false, encoded));
    }
}
