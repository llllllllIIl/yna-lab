using YnaLab.Bridge.Events;
using YnaLab.Bridge.SystemInfo;

namespace YnaLab.Bridge.Audio;

/// <summary>
/// One capture shared by every listener. It starts with the first one, stops ten seconds after the last one has
/// left, follows the default output device, and keeps the PC awake meanwhile.
/// Starting, stopping and changing device happen one at a time behind <see cref="_control"/>, which neither the
/// capture callback nor the pump ever needs.
/// </summary>
public sealed class AudioBroadcaster : IStreamingState, IDisposable
{
    public static readonly TimeSpan Grace = TimeSpan.FromSeconds(10);

    /// <summary>Plugging in headphones raises several events in a row.</summary>
    public static readonly TimeSpan RestartDelay = TimeSpan.FromMilliseconds(300);

    /// <summary>How long to wait after each attempt that fails: a Bluetooth device takes a moment to be ready.</summary>
    private static readonly TimeSpan[] RetryDelays = [TimeSpan.FromSeconds(0.5), TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(2)];

    /// <summary>A capture that has run for this long was a good one: what happens next is a new problem.</summary>
    private static readonly TimeSpan Healthy = TimeSpan.FromSeconds(10);

    private const string Unavailable = "Non riesco a catturare l'audio del PC.";

    private readonly IPcmSource _source;
    private readonly IEncoderFactory _encoders;
    private readonly IKeepAwake _keepAwake;
    private readonly EqState _eq;
    private readonly IEventBus _events;
    private readonly TimeProvider _time;
    private readonly ILogger<AudioBroadcaster> _log;
    private readonly SemaphoreSlim _control = new(1, 1);
    private readonly ITimer _restartTimer;

    private volatile CapturePump? _pump; // null while nobody listens
    private PcmFormat _format = null!;
    private long? _runningSince;
    private volatile Exception? _interruption;
    private int _failures;
    private bool _noticed;
    private int _restartWaiting, _disposed;

    public AudioBroadcaster(IPcmSource source, IEncoderFactory encoders, IKeepAwake keepAwake, EqState eq, IEventBus events,
        TimeProvider time, ILogger<AudioBroadcaster> log)
    {
        (_source, _encoders, _keepAwake, _eq, _events, _time, _log) = (source, encoders, keepAwake, eq, events, time, log);
        _restartTimer = time.CreateTimer(_ => AskRestart(), null, Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
        source.Interrupted += OnInterrupted;
    }

    public bool IsStreaming => _pump is { } pump && pump.Streams.Any(s => s.HasListeners);

    /// <summary>Dispose the listener to leave. Throws <see cref="AudioUnavailableException"/> when there is no sound to give.</summary>
    public async Task<AudioListener> ListenAsync(AudioCodec codec, CancellationToken ct)
    {
        AudioStream stream;
        AudioListener listener;
        await _control.WaitAsync(ct);
        try
        {
            var pump = _pump ?? StartCapture();
            var existing = pump.Streams.FirstOrDefault(s => s.Codec == codec);
            stream = existing ?? CreateStream(codec);
            listener = stream.Add(onIdle: () => _ = CloseAsync(stream, onlyIfIdle: true));
            if (existing is null) pump.Streams = [.. pump.Streams, stream];
        }
        finally
        {
            _control.Release();
        }

        try
        {
            await stream.Ready.WaitAsync(ct);
            return listener;
        }
        catch (Exception ex)
        {
            listener.Dispose();
            if (ex is AudioUnavailableException) await CloseAsync(stream);
            throw;
        }
    }

    private AudioStream CreateStream(AudioCodec codec) => codec switch
    {
        AudioCodec.Pcm16 => new Pcm16Stream(_format, _time),
        AudioCodec.Aac => new AacStream(_format, _encoders, OnGaveUp, _time, _log),
        AudioCodec.Mp3 => new Mp3Stream(_format, _encoders, _eq, OnGaveUp, _time, _log),
        _ => throw new ArgumentOutOfRangeException(nameof(codec)),
    };

    /// <summary>The encoder of one codec is lost: the others go on.</summary>
    private void OnGaveUp(AudioStream stream, AudioUnavailableException reason) => _ = AbandonAsync(stream, reason);

    private async Task AbandonAsync(AudioStream stream, AudioUnavailableException reason)
    {
        await CloseAsync(stream); // first, so that a phone that comes back at once finds a new encoder
        stream.End(reason);
    }

    private async Task CloseAsync(AudioStream stream, bool onlyIfIdle = false)
    {
        await _control.WaitAsync();
        try
        {
            if (_pump is not { } pump || !pump.Streams.Contains(stream) || (onlyIfIdle && stream.HasListeners)) return;
            pump.Streams = [.. pump.Streams.Where(s => s != stream)];
            stream.Dispose();
            if (pump.Streams.Length == 0) StopCapture();
        }
        finally
        {
            _control.Release();
        }
    }

    private CapturePump StartCapture()
    {
        var pump = new CapturePump(_time, _log);
        _source.Data += pump.Write;
        try
        {
            StartSource();
        }
        catch (Exception ex)
        {
            _source.Data -= pump.Write;
            pump.Dispose();
            throw CaptureFailed(ex);
        }
        (_failures, _interruption) = (0, null);
        _keepAwake.Acquire();
        return _pump = pump;
    }

    private void StartSource()
    {
        _format = _source.Start();
        _runningSince = _time.GetTimestamp();
        _log.LogInformation("PC audio: capturing {SampleRate} Hz, {Channels} channels", _format.SampleRate, _format.Channels);
    }

    /// <param name="error">Why it must stop, when it is not our choice.</param>
    private void StopSource(Exception? error)
    {
        if (_runningSince is { } since)
        {
            if (_time.GetElapsedTime(since) >= Healthy) (_failures, _noticed) = (0, false);
            else if (error is not null) _failures++;
        }
        _runningSince = null;
        try { _source.Stop(); }
        catch (Exception ex) { _log.LogWarning(ex, "PC audio did not stop cleanly"); }
    }

    private void StopCapture()
    {
        var pump = _pump!;
        _pump = null;
        _restartTimer.Change(Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
        StopSource(null);
        _source.Data -= pump.Write;
        pump.Dispose();
        _keepAwake.Release();
    }

    private void OnInterrupted(Exception? error)
    {
        if (error is not null) _interruption = error;
        _restartTimer.Change(RestartDelay, Timeout.InfiniteTimeSpan);
    }

    /// <summary>One restart that waits for its turn is enough, however many events arrive while a slow device opens.</summary>
    private void AskRestart()
    {
        if (Interlocked.Exchange(ref _restartWaiting, 1) == 0) _ = RestartAsync();
    }

    /// <summary>The listeners stay where they are and get silence until the sound is back.</summary>
    private async Task RestartAsync()
    {
        await _control.WaitAsync();
        try
        {
            Volatile.Write(ref _restartWaiting, 0);
            if (_pump is not { } pump) return;
            var error = _interruption;
            StopSource(error);
            // Whatever the old capture said until it stopped is dealt with here.
            _interruption = null;
            _restartTimer.Change(Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
            pump.Hole();
            if (_failures <= RetryDelays.Length)
            {
                try
                {
                    StartSource();
                    return;
                }
                catch (Exception ex)
                {
                    error = ex;
                    _failures++;
                }
            }
            if (_failures <= RetryDelays.Length)
            {
                _log.LogWarning(error, "PC audio not available: trying again");
                _restartTimer.Change(RetryDelays[_failures - 1], Timeout.InfiniteTimeSpan);
                return;
            }

            var reason = CaptureFailed(error!);
            foreach (var stream in pump.Streams)
            {
                stream.End(reason);
                stream.Dispose();
            }
            StopCapture();
        }
        finally
        {
            _control.Release();
        }
    }

    /// <summary>The phones that are not listening hear about it too, once: they will not get the error of the stream.</summary>
    private AudioUnavailableException CaptureFailed(Exception cause)
    {
        _log.LogWarning(cause, "PC audio cannot be captured");
        if (!_noticed) _events.Publish(new { type = "notice", code = "audio", text = Unavailable });
        _noticed = true;
        return new AudioUnavailableException(Unavailable, cause);
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) == 1) return;
        _source.Interrupted -= OnInterrupted;
        _restartTimer.Dispose();
        // Never given back: nothing starts again. A driver that hangs must not keep the bridge open.
        if (!_control.Wait(TimeSpan.FromSeconds(5))) return;
        if (_pump is not { } pump) return;
        foreach (var stream in pump.Streams) stream.Dispose();
        StopCapture();
    }
}
