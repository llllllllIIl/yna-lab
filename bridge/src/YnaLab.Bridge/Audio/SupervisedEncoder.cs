using System.Threading.Channels;

namespace YnaLab.Bridge.Audio;

/// <summary>Sound for the encoder; <paramref name="Lost"/> when something is missing before it.</summary>
internal readonly record struct EncoderInput(float[] Samples, int SampleRate, long CapturedAt, bool Lost);

/// <summary>The receiving side of one encoder process: a new process gets a new one.</summary>
internal abstract class EncoderOutput
{
    /// <summary>Called before the samples are written.</summary>
    public virtual void Fed(EncoderInput input) { }

    public abstract void Bytes(ReadOnlyMemory<byte> encoded);
}

/// <summary>
/// One encoder process behind its own queue and task: when it is slow only its listeners wait, never the capture or
/// the other codecs. When it dies it starts again, at most three times in thirty seconds; then the stream ends.
/// </summary>
internal sealed class SupervisedEncoder : IDisposable
{
    public const int MaxRestarts = 3;
    public static readonly TimeSpan RestartWindow = TimeSpan.FromSeconds(30);

    private const string Unavailable = "Non riesco a comprimere l'audio del PC.";
    private const int QueueLength = 128; // more than a second of blocks

    private readonly IEncoderFactory _factory;
    private readonly AudioCodec _codec;
    private readonly int _outputRate;
    private readonly bool _live;
    private readonly Func<int, EncoderOutput> _newOutput;
    private readonly Action<AudioUnavailableException> _gaveUp;
    private readonly TimeProvider _time;
    private readonly ILogger _log;
    private readonly TaskCompletionSource _ready = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly Queue<long> _restarts = new();
    private readonly Channel<(EncoderInput Input, long Number)> _queue = Channel.CreateBounded<(EncoderInput, long)>(
        new BoundedChannelOptions(QueueLength) { FullMode = BoundedChannelFullMode.DropOldest, SingleReader = true });

    private long _written;
    private volatile IAudioEncoder? _encoder;
    private volatile bool _disposed;
    private EncoderOutput _output = null!;

    /// <param name="live">
    /// The listeners want the present: what piles up while the process starts is thrown away instead of arriving late.
    /// </param>
    /// <param name="newOutput">Gets the sample rate of what will be written.</param>
    /// <param name="gaveUp">Called once if the encoder cannot start or keeps dying.</param>
    public SupervisedEncoder(IEncoderFactory factory, AudioCodec codec, int inputRate, int outputRate, bool live,
        Func<int, EncoderOutput> newOutput, Action<AudioUnavailableException> gaveUp, TimeProvider time, ILogger log)
    {
        (_factory, _codec, _outputRate, _live) = (factory, codec, outputRate, live);
        (_newOutput, _gaveUp, _time, _log) = (newOutput, gaveUp, time, log);
        _ = Task.Run(() => RunAsync(inputRate));
    }

    /// <summary>Completes when the first process has started, fails when it cannot.</summary>
    public Task Ready => _ready.Task;

    /// <summary>Never waits: when the encoder is more than a second behind, the oldest sound is dropped.</summary>
    public void Write(EncoderInput input) => _queue.Writer.TryWrite((input, ++_written));

    private async Task RunAsync(int inputRate)
    {
        try
        {
            Open(inputRate);
            _ready.SetResult();
            var lost = !TryWarmUp(inputRate) && Restart(inputRate);
            long? last = null;
            await foreach (var (input, number) in _queue.Reader.ReadAllAsync())
            {
                if (_disposed) return;
                lost |= last is not null && number != last + 1;
                last = number;
                if (input.SampleRate != inputRate)
                {
                    inputRate = input.SampleRate;
                    _encoder!.Dispose();
                    Open(inputRate);
                    if (!TryWarmUp(inputRate)) Restart(inputRate);
                    lost = true;
                }
                lost = !TryWrite(input with { Lost = input.Lost || lost }) && Restart(inputRate);
            }
        }
        catch (Exception ex) when (!_disposed)
        {
            _log.LogWarning(ex, "Encoder {Codec} given up", _codec);
            var reason = ex as AudioUnavailableException ?? new AudioUnavailableException(Unavailable, ex);
            _ready.TrySetException(reason);
            _gaveUp(reason);
        }
        catch (Exception) when (_disposed)
        {
            _ready.TrySetException(new AudioUnavailableException(Unavailable));
        }
        finally
        {
            _encoder?.Dispose();
        }
    }

    private void Open(int inputRate)
    {
        _output = _newOutput(inputRate);
        _encoder = _factory.Start(_codec, inputRate, _outputRate, _output.Bytes);
        if (_disposed) throw new ObjectDisposedException(nameof(SupervisedEncoder));
    }

    /// <summary>
    /// A new process needs half a second before it reads anything. It gets a little silence, and when it has taken it
    /// the sound that was waiting is old: it is thrown away.
    /// </summary>
    private bool TryWarmUp(int inputRate)
    {
        if (!_live) return true;
        var silence = new float[inputRate / 10 * 2];
        if (!TryWrite(new EncoderInput(silence, inputRate, _time.GetTimestamp() - _time.TimestampFrequency / 10, false))) return false;
        while (_queue.Reader.TryRead(out _)) { }
        return true;
    }

    private bool TryWrite(EncoderInput input)
    {
        try
        {
            _output.Fed(input);
            _encoder!.Write(input.Samples);
            return true;
        }
        catch (IOException) when (!_disposed)
        {
            return false;
        }
    }

    /// <summary>Returns true, "something was lost", or throws when it has died too often.</summary>
    private bool Restart(int inputRate)
    {
        do
        {
            _encoder!.Dispose();
            while (_restarts.TryPeek(out var first) && _time.GetElapsedTime(first) >= RestartWindow) _restarts.Dequeue();
            if (_restarts.Count == MaxRestarts) throw new AudioUnavailableException(Unavailable);
            _restarts.Enqueue(_time.GetTimestamp());
            _log.LogWarning("Encoder {Codec} died: starting it again", _codec);
            Open(inputRate);
        } while (!TryWarmUp(inputRate));
        return true;
    }

    public void Dispose()
    {
        _disposed = true;
        _queue.Writer.TryComplete();
        _encoder?.Dispose();
    }
}
