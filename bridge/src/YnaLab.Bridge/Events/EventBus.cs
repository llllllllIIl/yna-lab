using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading.Channels;
using YnaLab.Bridge.Common;

namespace YnaLab.Bridge.Events;

/// <summary>
/// Numbers the events, remembers the last ones for the phones that come back after a drop, and gives each phone its own
/// queue: publishing never waits, so a phone that stopped reading cannot hold up the others.
/// </summary>
internal sealed class EventBus : IEventBus
{
    public const string Status = "status", Media = "media";
    private const int Remembered = 500;

    private sealed record Past(long Seq, string? Key, byte[] Message);

    private readonly Lock _lock = new();
    private readonly List<Past> _past = [];
    private readonly List<EventListener> _listeners = [];
    private long _seq, _forgotten;

    public EventBus(TimeProvider time)
    {
        // Starting from the clock, the numbers keep growing after a restart and an old one is recognized as too old.
        _seq = _forgotten = time.GetUtcNow().ToUnixTimeMilliseconds();
    }

    public event Action<int>? Connected;

    /// <summary>Raised when a phone chooses its live topics.</summary>
    public event Action? WatchChanged;

    public int Listeners
    {
        get { lock (_lock) return _listeners.Count; }
    }

    public bool IsWatched(string topic)
    {
        lock (_lock) return _listeners.Exists(l => l.Topics.Contains(topic));
    }

    public void Publish(object message)
    {
        var json = JsonSerializer.SerializeToNode(message, message.GetType(), BridgeJson.Options)!.AsObject();
        var type = (string?)json["type"] ?? throw new ArgumentException("An event needs a type.", nameof(message));
        lock (_lock)
        {
            json.Insert(json.IndexOf("type") + 1, "seq", ++_seq);
            var bytes = JsonSerializer.SerializeToUtf8Bytes(json);
            // The present state of the PC is told again at every connection: there is no point in remembering the old ones.
            var isLive = type is Status or Media;
            if (!isLive) Remember(new Past(_seq, KeyOf(type, json), bytes));
            foreach (var listener in _listeners)
                if (!isLive || listener.Topics.Contains(type)) listener.Offer(bytes);
        }
    }

    /// <param name="since">The last number that the phone received, if it is coming back.</param>
    public Joining Join(EventListener listener, long? since)
    {
        Joining joining;
        int listeners;
        lock (_lock)
        {
            var isLost = since is { } last && (last < _forgotten || last > _seq);
            byte[][] missed = since is null || isLost ? [] : [.. _past.Where(p => p.Seq > since).Select(p => p.Message)];
            joining = new Joining(missed.Length > 0 ? since!.Value : _seq, isLost, missed);
            listener.Clear();
            if (!_listeners.Contains(listener)) _listeners.Add(listener);
            listeners = _listeners.Count;
        }
        Connected?.Invoke(listeners);
        return joining;
    }

    public void Watch(EventListener listener, IEnumerable<string> topics)
    {
        lock (_lock) listener.Topics = topics.Where(t => t is Status or Media).ToHashSet();
        WatchChanged?.Invoke();
    }

    public void Leave(EventListener listener)
    {
        lock (_lock) _listeners.Remove(listener);
    }

    private void Remember(Past past)
    {
        if (past.Key is not null) _past.RemoveAll(p => p.Key == past.Key);
        _past.Add(past);
        if (_past.Count <= Remembered) return;
        _forgotten = _past[0].Seq;
        _past.RemoveAt(0);
    }

    /// <summary>Of a chat, a delivery or the installation of a voice only the last state matters.</summary>
    private static string? KeyOf(string type, JsonObject json) => type switch
    {
        "chat" => $"chat {json["chat"]?["id"]}",
        "delivery" => $"delivery {json["id"]}",
        "voices" => type,
        _ => null,
    };
}

/// <summary>What a phone receives at the start: the number to remember, if it missed too much, and the events it missed.</summary>
internal sealed record Joining(long Seq, bool IsLost, IReadOnlyList<byte[]> Missed);

/// <summary>The queue of one phone.</summary>
internal sealed class EventListener
{
    private const int Longest = 256;

    private readonly Channel<byte[]> _queue = Channel.CreateBounded<byte[]>(Longest);

    public HashSet<string> Topics { get; set; } = [];

    /// <summary>True when the phone was too slow and lost something: it has to start again.</summary>
    public bool IsBehind { get; private set; }

    public void Offer(byte[] message)
    {
        if (!IsBehind && !_queue.Writer.TryWrite(message)) IsBehind = true;
    }

    public void Clear()
    {
        while (_queue.Reader.TryRead(out _)) { }
        IsBehind = false;
    }

    public ValueTask<byte[]> NextAsync(CancellationToken ct) => _queue.Reader.ReadAsync(ct);
}
