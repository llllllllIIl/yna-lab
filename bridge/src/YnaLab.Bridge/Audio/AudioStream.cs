namespace YnaLab.Bridge.Audio;

/// <summary>
/// The sound in one codec, made once for all the phones that want it. Write and Tick are called by the pump, one at
/// a time, and never wait.
/// </summary>
internal abstract class AudioStream(AudioCodec codec, int queueLength, TimeProvider time) : IDisposable
{
    private readonly Lock _lock = new();
    private volatile AudioListener[] _listeners = [];
    private AudioUnavailableException? _ended;
    private ITimer? _idleTimer;

    public AudioCodec Codec => codec;
    public bool HasListeners => _listeners.Length > 0;

    /// <summary>What a listener who arrives now will get.</summary>
    protected abstract AudioFormat Format { get; }

    /// <summary>Completes when sound can flow, fails when it cannot.</summary>
    public virtual Task Ready => Task.CompletedTask;

    public abstract void Write(StereoBlock block);

    /// <summary>Every 50 ms, also while the PC is quiet and nothing is written.</summary>
    public abstract void Tick(long now);

    /// <param name="onIdle">Called when nobody has listened for <see cref="AudioBroadcaster.Grace"/>.</param>
    public AudioListener Add(Action onIdle)
    {
        var listener = new AudioListener(Format, queueLength, l => Remove(l, onIdle));
        lock (_lock)
        {
            _idleTimer?.Dispose();
            if (_ended is not null) listener.End(_ended);
            _listeners = [.. _listeners, listener];
        }
        OnArrival();
        return listener;
    }

    private void Remove(AudioListener listener, Action onIdle)
    {
        lock (_lock)
        {
            _listeners = [.. _listeners.Where(l => l != listener)];
            if (_listeners.Length > 0) return;
            _idleTimer?.Dispose();
            _idleTimer = time.CreateTimer(_ => onIdle(), null, AudioBroadcaster.Grace, Timeout.InfiniteTimeSpan);
        }
    }

    /// <summary>The sound is over for everybody.</summary>
    public void End(AudioUnavailableException reason)
    {
        lock (_lock)
        {
            _ended = reason;
            foreach (var listener in _listeners) listener.End(reason);
        }
    }

    protected virtual void OnArrival() { }

    protected void Send(AudioPacket packet)
    {
        foreach (var listener in _listeners) listener.Offer(packet);
    }

    public virtual void Dispose()
    {
        lock (_lock) _idleTimer?.Dispose();
    }
}
