using YnaLab.Bridge.Common;

namespace YnaLab.Bridge.Chats;

/// <summary>The sessions that YNA Lab started, remembered on disk: after a restart they are still not the user's chats.</summary>
internal sealed class OwnSessions(BridgeOptions options, ILogger<OwnSessions> log) : IOwnSessions
{
    private const int Kept = 1000;

    private readonly string _path = Path.Combine(options.DataDir, "own-sessions.json");
    private readonly Lock _lock = new();
    private List<string>? _ids;

    public void Add(string sessionId)
    {
        lock (_lock)
        {
            var ids = Load();
            if (ids.Contains(sessionId, StringComparer.OrdinalIgnoreCase)) return;
            ids.Add(sessionId);
            if (ids.Count > Kept) ids.RemoveRange(0, ids.Count - Kept);
            SavedJson.Write(_path, ids, log);
        }
    }

    public bool Contains(string sessionId)
    {
        lock (_lock) return Load().Contains(sessionId, StringComparer.OrdinalIgnoreCase);
    }

    private List<string> Load() => _ids ??= SavedJson.Read<List<string>>(_path, log) ?? [];
}
