using System.Collections.Concurrent;

namespace YnaLab.Bridge.Chats;

/// <summary>The chats that the bridge itself is continuing right now, each with its own Claude.</summary>
internal sealed class ChatRuns
{
    private readonly ConcurrentDictionary<string, ChatRun> _runs = new(StringComparer.OrdinalIgnoreCase);

    public ChatRun? Find(string chatId) => _runs.GetValueOrDefault(chatId);

    public void Add(ChatRun run) => _runs[run.ChatId] = run;

    public void Remove(ChatRun run) => _runs.TryRemove(KeyValuePair.Create(run.ChatId, run));
}
