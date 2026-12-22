using System.Threading.Channels;

namespace YnaLab.Bridge.Audio;

/// <summary>A captured block, already stereo. The samples are shared by all the streams: read only.</summary>
internal sealed record StereoBlock(float[] Samples, int SampleRate, long CapturedAt, long End, bool Lost)
{
    public int Frames => Samples.Length / 2;
}

/// <summary>
/// The only path from the sound card to the listeners. The capture thread copies its block into a queue and goes
/// back to work; one task takes the blocks out and gives them to the streams. A clock tick travels in the same
/// queue, so that everything the streams do happens in order on that task.
/// </summary>
internal sealed class CapturePump : IDisposable
{
    public static readonly TimeSpan TickPeriod = TimeSpan.FromMilliseconds(50);

    /// <summary>A program can keep its audio open and play nothing for hours: after this long it counts as quiet.</summary>
    private static readonly TimeSpan QuietAfter = TimeSpan.FromSeconds(1);

    private const int Capacity = 128; // more than a second of blocks

    /// <summary>A tick has no samples.</summary>
    private readonly record struct Item(PcmFormat? Format, float[]? Samples, long At, long Number);

    private readonly TimeProvider _time;
    private readonly ILogger _log;
    private readonly ITimer _clock;
    private readonly Channel<Item> _queue = Channel.CreateBounded<Item>(new BoundedChannelOptions(Capacity)
    {
        FullMode = BoundedChannelFullMode.DropOldest,
        SingleReader = true,
    });

    private volatile AudioStream[] _streams = [];
    private long _written, _read;
    private long _zeros;

    public CapturePump(TimeProvider time, ILogger log)
    {
        _time = time;
        _log = log;
        _ = Task.Run(RunAsync);
        _clock = time.CreateTimer(_ => _queue.Writer.TryWrite(new Item(null, null, time.GetTimestamp(), 0)), null, TickPeriod, TickPeriod);
    }

    public AudioStream[] Streams
    {
        get => _streams;
        set => _streams = value;
    }

    /// <summary>Runs on the capture thread: one copy, no lock, no waiting.</summary>
    public void Write(PcmBlock block) =>
        _queue.Writer.TryWrite(new Item(block.Format, block.Samples.ToArray(), block.CapturedAt, ++_written));

    /// <summary>The capture was interrupted: the next block comes after a hole. Call it while nothing is captured.</summary>
    public void Hole() => _written++;

    private async Task RunAsync()
    {
        await foreach (var item in _queue.Reader.ReadAllAsync())
        {
            try
            {
                if (item.Samples is null) Tick(item.At);
                else Block(item.Format!, item.Samples, item.At, item.Number);
            }
            catch (Exception ex)
            {
                _log.LogError(ex, "Audio block not delivered");
            }
        }
    }

    private void Tick(long now)
    {
        foreach (var stream in _streams) stream.Tick(now);
    }

    private void Block(PcmFormat format, float[] samples, long capturedAt, long number)
    {
        var lost = number != _read + 1;
        _read = number;

        // A program can play a sample that is not a number: one ends ffmpeg and stays in the equalizer for good.
        for (var i = 0; i < samples.Length; i++)
            if (!float.IsFinite(samples[i])) samples[i] = 0;

        var frames = samples.Length / format.Channels;
        _zeros = samples.AsSpan().ContainsAnyExcept(0f) ? 0 : _zeros + frames;
        if (_zeros > QuietAfter.TotalSeconds * format.SampleRate) return;

        var end = capturedAt + frames * _time.TimestampFrequency / format.SampleRate;
        var block = new StereoBlock(PcmConversion.ToStereo(samples, format.Channels), format.SampleRate, capturedAt, end, lost);
        foreach (var stream in _streams) stream.Write(block);
    }

    public void Dispose()
    {
        _streams = [];
        _clock.Dispose();
        _queue.Writer.TryComplete();
    }
}
