using YnaLab.Bridge.Common;

namespace YnaLab.Bridge.Chats;

/// <summary>Keeps what was read of each chat in the bridge's data folder, one file per chat. A damaged file only means reading that chat again.</summary>
internal sealed class TranscriptStore(string folder, ILogger log)
{
    /// <summary>To be raised when the rules for reading a session file change: then everything is read again.</summary>
    private const int Version = 1;

    private sealed record Saved(int Version, Transcript Transcript);

    public Transcript? Load(string chatId)
    {
        try
        {
            return SavedJson.Read<Saved>(PathOf(chatId), log) is { Version: Version, Transcript: { } chat } && chat.Id == chatId ? chat : null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    public void Save(Transcript chat)
    {
        lock (chat.Gate) SavedJson.Write(PathOf(chat.Id), new Saved(Version, chat), log);
    }

    /// <summary>Forgets the chats that Claude Code has deleted: their words must not stay behind here.</summary>
    public void KeepOnly(IReadOnlySet<string> chatIds)
    {
        if (!Directory.Exists(folder)) return;
        foreach (var file in Directory.EnumerateFiles(folder))
        {
            if (chatIds.Contains(Path.GetFileNameWithoutExtension(file))) continue;
            try { File.Delete(file); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { log.LogWarning("An old index file could not be deleted: {Reason}", e.Message); }
        }
    }

    private string PathOf(string chatId) => Path.Combine(folder, chatId + ".json");
}
