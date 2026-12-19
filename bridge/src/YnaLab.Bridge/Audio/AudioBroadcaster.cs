using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Threading.Channels;
using YnaLab.Bridge.SystemInfo;

namespace YnaLab.Bridge.Audio;

/// <summary>
/// One capture and one encoder shared by every listener. Starts with the first listener, stops
/// ten seconds after the last one leaves, fills silent gaps, applies the equalizer, and keeps the
/// PC awake while anyone listens.
/// </summary>
public sealed class AudioBroadcaster(IPcmSource source, IEncoderFactory encoders, IKeepAwake keepAwake, EqState eq, TimeProvider time)
    : IStreamingState
{
    public static readonly TimeSpan Grace = TimeSpan.FromSeconds(10);
    private static readonly TimeSpan SilenceTick = TimeSpan.FromMilliseconds(50);

    private readonly Lock _lock = new();
    private readonly List<Channel<ReadOnlyMemory<byte>>> _subscribers = [];
    // Read without the lock: the encoder's output thread must never wait for it, or a full pipe deadlocks.
    private volatile Channel<ReadOnlyMemory<byte>>[] _snapshot = [];
    private bool _running;
    private IMp3Encoder? _encoder;
    private Equalizer? _equalizer;
    private int _eqVersion = -1;
    private SilenceFiller? _filler;
    private ITimer? _silenceTimer;
    private ITimer? _stopTimer;
    private long _lastData;

    public bool IsStreaming => _snapshot.Length > 0;

    public async IAsyncEnumerable<ReadOnlyMemory<byte>> Subscribe([EnumeratorCancellation] CancellationToken ct)
    {
        var channel = Channel.CreateBounded<ReadOnlyMemory<byte>>(new BoundedChannelOptions(64)
        {
            FullMode = BoundedChannelFullMode.DropOldest,
            SingleReader = true,
        });
        Add(channel);
        try
        {
            await foreach (var block in channel.Reader.ReadAllAsync(ct)) yield return block;
        }
        finally
        {
            Remove(channel);
        }
    }

    private void Add(Channel<ReadOnlyMemory<byte>> channel)
    {
        lock (_lock)
        {
            if (!_running)
            {
                StartUnlocked(); // throws before anything is registered; a partial start is undone inside
            }
            _subscribers.Add(channel);
            _snapshot = [.. _subscribers];
            _stopTimer?.Dispose();
            _stopTimer = null;
        }
    }

    private void Remove(Channel<ReadOnlyMemory<byte>> channel)
    {
        lock (_lock)
        {
            _subscribers.Remove(channel);
            _snapshot = [.. _subscribers];
            channel.Writer.TryComplete();
            if (_subscribers.Count == 0 && _running)
            {
                _stopTimer?.Dispose();
                _stopTimer = time.CreateTimer(_ => StopIfIdle(), null, Grace, Timeout.InfiniteTimeSpan);
            }
        }
    }

    private void StartUnlocked()
    {
        var encoder = encoders.Start(source.SampleRate, source.Channels);
        try
        {
            encoder.Mp3 += Broadcast;
            _encoder = encoder;
            _equalizer = new Equalizer(source.SampleRate, source.Channels);
            _eqVersion = -1;
            _filler = new SilenceFiller(source.SampleRate, source.Channels);
            _lastData = time.GetTimestamp();
            source.Data += OnData;
            _running = true;
            source.Start();
        }
        catch
        {
            _running = false;
            source.Data -= OnData;
            encoder.Mp3 -= Broadcast;
            encoder.Dispose();
            _encoder = null;
            throw;
        }
        keepAwake.Acquire();
        _silenceTimer = time.CreateTimer(_ => OnSilenceTick(), null, SilenceTick, SilenceTick);
    }

    private void StopIfIdle()
    {
        lock (_lock)
        {
            if (!_running || _subscribers.Count > 0) return;
            _running = false;
            _silenceTimer?.Dispose();
            _silenceTimer = null;
            source.Data -= OnData;
            try { source.Stop(); } catch { }
            if (_encoder is not null)
            {
                _encoder.Mp3 -= Broadcast;
                _encoder.Dispose();
                _encoder = null;
            }
            keepAwake.Release();
        }
    }

    private void OnData(ReadOnlyMemory<byte> pcm)
    {
        lock (_lock)
        {
            if (!_running || _encoder is null) return;
            var copy = pcm.ToArray();
            ApplyEq(copy);
            _encoder.Write(copy);
            _lastData = time.GetTimestamp();
        }
    }

    private void OnSilenceTick()
    {
        lock (_lock)
        {
            if (!_running || _encoder is null || _filler is null) return;
            var silence = _filler.Fill(time.GetElapsedTime(_lastData));
            if (silence.Length == 0) return;
            _encoder.Write(silence);
            _lastData = time.GetTimestamp();
        }
    }

    private void ApplyEq(byte[] pcm)
    {
        if (_equalizer is null) return;
        if (_eqVersion != eq.Version)
        {
            _eqVersion = eq.Version;
            _equalizer.Apply(eq.Current);
        }
        _equalizer.Process(MemoryMarshal.Cast<byte, float>(pcm.AsSpan(0, pcm.Length - pcm.Length % 4)));
    }

    private void Broadcast(ReadOnlyMemory<byte> mp3)
    {
        foreach (var t in _snapshot) t.Writer.TryWrite(mp3);
    }
}
