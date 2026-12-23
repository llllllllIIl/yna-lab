using System.Runtime.CompilerServices;
using System.Threading.Channels;

namespace YnaLab.Bridge.Audio;

/// <summary>How the packets are made; sent to the phone before the first one and when it changes.</summary>
public sealed record AudioFormat(AudioCodec Codec, int SampleRate, int FramesPerPacket)
{
    /// <summary>The PC's own sample rate for a compressed stream, unless it is one of the high ones, which add nothing there.</summary>
    public static int CompressedRate(int sampleRate) => sampleRate is 44100 or 48000 ? sampleRate : 48000;
}

/// <param name="Lost">Something is missing before this packet.</param>
/// <param name="Payload">Empty for silence. For MP3 a piece of the stream, not aligned to its frames.</param>
public sealed record AudioPacket(AudioFormat Format, int Frames, long CapturedAt, bool Lost, bool Silence, ReadOnlyMemory<byte> Payload);

/// <summary>
/// One phone's queue. When the phone is slower than the sound the oldest packets are dropped, their numbers are
/// missing and the next packet says that something was lost: nobody else notices.
/// </summary>
public sealed class AudioListener : IDisposable
{
    public readonly record struct Delivery(AudioPacket Packet, uint Number, bool Lost);

    private readonly Channel<(AudioPacket Packet, uint Number)> _queue;
    private readonly Action<AudioListener> _leave;
    private readonly Lock _lock = new();
    private uint _next;
    private bool _left;

    internal AudioListener(AudioFormat format, int capacity, Action<AudioListener> leave)
    {
        Format = format;
        _leave = leave;
        _queue = Channel.CreateBounded<(AudioPacket, uint)>(new BoundedChannelOptions(capacity)
        {
            FullMode = BoundedChannelFullMode.DropOldest,
            SingleReader = true,
        });
    }

    /// <summary>The format when the listener arrived; every packet carries its own.</summary>
    public AudioFormat Format { get; }

    /// <summary>Never waits. AAC frames and silence come from different threads: the lock keeps the numbers in order.</summary>
    internal void Offer(AudioPacket packet)
    {
        lock (_lock) _queue.Writer.TryWrite((packet, _next++));
    }

    /// <summary>No more packets: the reader gets the ones still queued, then the reason.</summary>
    internal void End(AudioUnavailableException reason) => _queue.Writer.TryComplete(reason);

    public async IAsyncEnumerable<Delivery> ReadAsync([EnumeratorCancellation] CancellationToken ct)
    {
        uint expected = 0;
        await foreach (var (packet, number) in _queue.Reader.ReadAllAsync(ct))
        {
            yield return new Delivery(packet, number, packet.Lost || number != expected);
            expected = number + 1;
        }
    }

    public void Dispose()
    {
        lock (_lock)
        {
            if (_left) return;
            _left = true;
        }
        _queue.Writer.TryComplete();
        _leave(this);
    }
}
