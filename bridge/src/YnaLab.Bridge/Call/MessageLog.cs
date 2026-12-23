using System.Text.Json;
using YnaLab.Bridge.Common;

namespace YnaLab.Bridge.Call;

/// <summary>A numbered message to the phone. Sound: the samples that follow it.</summary>
internal sealed record Outgoing(int Seq, string Type, byte[] Json, byte[]? Sound);

/// <summary>
/// The messages of a call, in order. Each connection reads them from where the phone had arrived: what was missed
/// during a drop and what happens now come out in the same way.
/// </summary>
internal sealed class MessageLog(int lastSeq)
{
    public const int KeptMessages = 500;
    public const int KeptSoundBytes = 24 * 1024 * 1024;

    private readonly Lock _lock = new();
    private readonly LinkedList<(Outgoing Message, string? Key)> _messages = [];
    private TaskCompletionSource _news = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private int _seq = lastSeq;
    private int _soundBytes;

    /// <param name="message">An object with a "type"; the number is added here.</param>
    /// <param name="sound">Samples to send right after it.</param>
    /// <param name="key">To take it back with <see cref="Remove"/>.</param>
    public void Add(object message, byte[]? sound = null, string? key = null)
    {
        lock (_lock)
        {
            var json = JsonSerializer.SerializeToNode(message, BridgeJson.Options)!.AsObject();
            json["seq"] = ++_seq;
            var type = json["type"]!.GetValue<string>();
            _messages.AddLast((new Outgoing(_seq, type, JsonSerializer.SerializeToUtf8Bytes(json, BridgeJson.Options), sound), key));
            _soundBytes += sound?.Length ?? 0;
            while (_messages.Count > KeptMessages) Drop(_messages.First!);
            for (var node = _messages.First; node is not null && _soundBytes > KeptSoundBytes;)
            {
                var next = node.Next;
                if (node.Value.Message.Sound is not null) Drop(node);
                node = next;
            }
            Wake();
        }
    }

    /// <summary>Takes back what was not sent yet, and what a reconnecting phone must not receive any more.</summary>
    public void Remove(string key) => RemoveWhere(m => m.Key == key);

    public void RemoveSounds() => RemoveWhere(m => m.Message.Sound is not null);

    /// <summary>The first message after this number, waiting for it if needed.</summary>
    public async Task<Outgoing> NextAsync(int after, CancellationToken ct)
    {
        while (true)
        {
            Task news;
            lock (_lock)
            {
                foreach (var (message, _) in _messages)
                {
                    if (message.Seq > after) return message;
                }
                news = _news.Task;
            }
            await news.WaitAsync(ct);
        }
    }

    private void RemoveWhere(Func<(Outgoing Message, string? Key), bool> match)
    {
        lock (_lock)
        {
            for (var node = _messages.First; node is not null;)
            {
                var next = node.Next;
                if (match(node.Value)) Drop(node);
                node = next;
            }
        }
    }

    private void Drop(LinkedListNode<(Outgoing Message, string? Key)> node)
    {
        _soundBytes -= node.Value.Message.Sound?.Length ?? 0;
        _messages.Remove(node);
    }

    private void Wake()
    {
        _news.TrySetResult();
        _news = new(TaskCreationOptions.RunContinuationsAsynchronously);
    }
}
