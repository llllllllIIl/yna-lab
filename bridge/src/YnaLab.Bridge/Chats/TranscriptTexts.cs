using Microsoft.Win32.SafeHandles;

namespace YnaLab.Bridge.Chats;

/// <summary>Reads from the session file the texts that are not kept in memory. The file is opened only if one is needed.</summary>
internal sealed class TranscriptTexts(Transcript chat) : IDisposable
{
    private SafeFileHandle? _file;

    public string Read(Entry entry)
    {
        try
        {
            _file ??= TranscriptFile.Open(chat.Path);
            var record = SessionLine.Parse(TranscriptFile.ReadBytes(_file, entry.Offset, entry.Length), entry.Offset);
            if (record.Id == entry.Id) return record.Text;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return entry.Text ?? ""; // the file was rewritten or deleted a moment ago
    }

    public void Dispose() => _file?.Dispose();
}
