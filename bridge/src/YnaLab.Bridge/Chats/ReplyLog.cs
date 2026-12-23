using YnaLab.Bridge.Common;

namespace YnaLab.Bridge.Chats;

internal sealed record SentReply(string ClientId, string DeliveryId, string Via, string ChatId, long From, DateTimeOffset At);

/// <summary>The replies already sent, on disk: a phone that asks again after a drop, or after a restart of the bridge, never sends twice.</summary>
internal sealed class ReplyLog(BridgeOptions options, ILogger<ReplyLog> log)
{
    private const int Kept = 1000;

    private readonly string _path = Path.Combine(options.DataDir, "replies.json");
    private readonly Lock _lock = new();
    private List<SentReply>? _replies;

    public SentReply? Find(string clientId)
    {
        lock (_lock) return Load().Find(r => string.Equals(r.ClientId, clientId, StringComparison.OrdinalIgnoreCase));
    }

    public void Add(SentReply reply)
    {
        lock (_lock)
        {
            var replies = Load();
            replies.Add(reply);
            if (replies.Count > Kept) replies.RemoveRange(0, replies.Count - Kept);
            SavedJson.Write(_path, replies, log);
        }
    }

    public void Remove(SentReply reply)
    {
        lock (_lock)
        {
            if (Load().Remove(reply)) SavedJson.Write(_path, _replies, log);
        }
    }

    /// <summary>A copy is born from a program, but it is a chat of the user.</summary>
    public bool IsCopy(string chatId)
    {
        lock (_lock) return Load().Exists(r => r.Via == ReplyWays.Copy && string.Equals(r.ChatId, chatId, StringComparison.OrdinalIgnoreCase));
    }

    private List<SentReply> Load() => _replies ??= SavedJson.Read<List<SentReply>>(_path, log) ?? [];
}
