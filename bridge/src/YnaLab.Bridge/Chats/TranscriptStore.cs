using System.Text.Json;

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
            using var file = File.OpenRead(PathOf(chatId));
            return JsonSerializer.Deserialize<Saved>(file) is { Version: Version, Transcript: { } transcript } && transcript.Id == chatId ? transcript : null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
        catch (Exception e) when (e is JsonException or NotSupportedException or InvalidOperationException)
        {
            log.LogWarning("The saved index of a chat is damaged and will be rebuilt: {Reason}", e.GetType().Name);
            return null;
        }
    }

    public void Save(Transcript transcript)
    {
        byte[] json;
        lock (transcript.Gate) json = JsonSerializer.SerializeToUtf8Bytes(new Saved(Version, transcript));
        try
        {
            Directory.CreateDirectory(folder);
            var path = PathOf(transcript.Id);
            File.WriteAllBytes(path + ".tmp", json);
            File.Move(path + ".tmp", path, overwrite: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            log.LogWarning("The index of a chat could not be saved: {Reason}", e.Message);
        }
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
