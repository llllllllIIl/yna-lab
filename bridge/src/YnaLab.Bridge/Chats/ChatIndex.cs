using System.Collections.Concurrent;
using Microsoft.Win32.SafeHandles;

namespace YnaLab.Bridge.Chats;

/// <summary>
/// Follows the session files of Claude Code: %USERPROFILE%\.claude\projects\&lt;folder&gt;\&lt;id&gt;.jsonl. Every refresh reads
/// only the bytes added since the last one. Chats appear one by one during the first reading, the newest first.
/// </summary>
internal sealed class ChatIndex
{
    private const int TailBytes = 64;
    private static readonly TimeSpan SaveEvery = TimeSpan.FromSeconds(30), FirstReadingPatience = TimeSpan.FromSeconds(8);

    private readonly string _projectsDir;
    private readonly TranscriptStore _store;
    private readonly TimeProvider _time;
    private readonly ILogger<ChatIndex> _log;
    private readonly ConcurrentDictionary<string, Transcript> _chats = new(StringComparer.OrdinalIgnoreCase);
    private readonly HashSet<string> _unsaved = new(StringComparer.OrdinalIgnoreCase);
    private readonly SemaphoreSlim _refreshing = new(1, 1);
    private DateTimeOffset _savedAt;

    public ChatIndex(BridgeOptions options, TimeProvider time, ILogger<ChatIndex> log)
    {
        _projectsDir = options.ClaudeProjectsDir;
        _store = new TranscriptStore(Path.Combine(options.DataDir, "chat-index"), log);
        _time = time;
        _log = log;
        _savedAt = time.GetUtcNow();
    }

    /// <summary>True when every chat has been read at least once.</summary>
    public bool IsComplete { get; private set; }

    public IEnumerable<Transcript> Chats => _chats.Values;

    /// <summary>The chats that are there but could not be read at the last look: somebody else holds their file.</summary>
    public IReadOnlyCollection<string> Unreadable { get; private set; } = [];

    public Transcript? Find(string id) => _chats.GetValueOrDefault(id);

    /// <summary>Claude Code begins a copy of a chat with the same records: what another chat has too is not new.</summary>
    public bool IsInAnotherChat(string recordId, string chatId)
    {
        foreach (var chat in Chats)
        {
            if (string.Equals(chat.Id, chatId, StringComparison.OrdinalIgnoreCase)) continue;
            lock (chat.Gate)
                if (chat.Entries.Exists(e => e.Id == recordId)) return true;
        }
        return false;
    }

    /// <summary>For who asks while the first reading goes on: better a moment later than "it does not exist".</summary>
    public Task WaitForFirstReadingAsync(CancellationToken ct) => IsComplete ? Task.CompletedTask : RefreshAsync(FirstReadingPatience, ct);

    /// <summary>Reads what is new. Callers take turns; whoever waits longer than <paramref name="patience"/> goes on with what is ready.</summary>
    public async Task RefreshAsync(TimeSpan? patience = null, CancellationToken ct = default)
    {
        if (!await _refreshing.WaitAsync(patience ?? Timeout.InfiniteTimeSpan, ct)) return;
        var work = Task.Run(() =>
        {
            try { Refresh(ct); }
            finally { _refreshing.Release(); }
        }, CancellationToken.None);
        if (patience is null) await work;
        else await Task.WhenAny(work, Task.Delay(patience.Value, ct));
    }

    public async Task SaveAsync()
    {
        await _refreshing.WaitAsync();
        try { Save(); }
        finally { _refreshing.Release(); }
    }

    private void Refresh(CancellationToken ct)
    {
        if (Files() is not { } files) return;
        List<string> unreadable = [];
        foreach (var file in files)
        {
            ct.ThrowIfCancellationRequested();
            try
            {
                Update(file, ct);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                _log.LogDebug("A session file could not be read now: {Reason}", e.Message);
                unreadable.Add(IdOf(file));
            }
        }
        Unreadable = unreadable;

        var ids = files.Select(IdOf).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var gone = _chats.Keys.Where(id => !ids.Contains(id)).ToList();
        foreach (var id in gone) _chats.TryRemove(id, out _);
        if (gone.Count > 0 || !IsComplete) _store.KeepOnly(ids);
        if (!IsComplete)
        {
            IsComplete = true;
            Save();
            _log.LogInformation("Chats read: {Chats}; records unknown: {Unknown}, unreadable: {Unreadable}",
                _chats.Count, _chats.Values.Sum(c => c.UnknownRecords), _chats.Values.Sum(c => c.UnreadableLines));
        }
        if (_time.GetUtcNow() - _savedAt >= SaveEvery) Save();
    }

    private void Save()
    {
        _savedAt = _time.GetUtcNow();
        foreach (var id in _unsaved)
            if (Find(id) is { } chat) _store.Save(chat);
        _unsaved.Clear();
    }

    /// <summary>
    /// Only the files one level down: the transcripts of sub-agents live deeper and are not conversations of their own.
    /// The size comes from the file itself, because a folder listing can be late while the file is open.
    /// </summary>
    private List<FileInfo>? Files()
    {
        if (!Directory.Exists(_projectsDir)) return [];
        try
        {
            return Directory.EnumerateDirectories(_projectsDir)
                .SelectMany(folder => Directory.EnumerateFiles(folder, "*.jsonl"))
                .Select(path => new FileInfo(path))
                .Where(file => file.Exists && Guid.TryParseExact(IdOf(file), "D", out _))
                .OrderByDescending(file => file.LastWriteTimeUtc)
                .DistinctBy(IdOf, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return null; // a folder deleted while it was being listed: next time
        }
    }

    private static string IdOf(FileInfo file) => Path.GetFileNameWithoutExtension(file.Name);

    private void Update(FileInfo file, CancellationToken ct)
    {
        var id = IdOf(file);
        var known = Find(id);
        if (known is not null && known.Path == file.FullName && known.SeenLength == file.Length && known.WrittenUtc == file.LastWriteTimeUtc) return;

        using var handle = TranscriptFile.Open(file.FullName);
        var chat = known ?? _store.Load(id);
        if (chat is null || !Continues(chat, file, handle))
        {
            chat = new Transcript { Id = id, Path = file.FullName, CreatedUtc = file.CreationTimeUtc };
            known = null;
        }

        var before = chat.Offset;
        try
        {
            TranscriptFile.ReadLines(handle, before, (line, offset, next) =>
            {
                var record = SessionLine.Parse(line, offset);
                lock (chat.Gate)
                {
                    chat.Add(record);
                    chat.Offset = next;
                }
            }, ct);
        }
        finally
        {
            if (chat.Offset != before)
            {
                chat.Tail = TailOf(handle, chat.Offset);
                _unsaved.Add(id);
            }
        }
        chat.SeenLength = file.Length;
        chat.WrittenUtc = file.LastWriteTimeUtc;
        if (known is null) _chats[id] = chat;
    }

    /// <summary>False if the file was cut, rewritten or replaced: then nothing of what was read can be trusted.</summary>
    private static bool Continues(Transcript chat, FileInfo file, SafeFileHandle handle) =>
        chat.Path == file.FullName
        && chat.CreatedUtc == file.CreationTimeUtc
        && chat.Offset <= RandomAccess.GetLength(handle)
        && chat.Tail.AsSpan().SequenceEqual(TailOf(handle, chat.Offset));

    private static byte[] TailOf(SafeFileHandle handle, long offset)
    {
        var length = (int)Math.Min(offset, TailBytes);
        return TranscriptFile.ReadBytes(handle, offset - length, length);
    }
}
