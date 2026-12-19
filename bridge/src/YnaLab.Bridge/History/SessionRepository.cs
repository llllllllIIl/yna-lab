using System.Collections.Concurrent;

namespace YnaLab.Bridge.History;

/// <summary>Claude Code sessions saved on this PC: %USERPROFILE%\.claude\projects\&lt;folder&gt;\&lt;id&gt;.jsonl.</summary>
public sealed class SessionRepository(string projectsDir)
{
    private readonly ConcurrentDictionary<string, (DateTime Mtime, SessionDetail? Detail)> _cache = new();

    public static bool IsValidId(string id) => Guid.TryParse(id, out _);

    public IReadOnlyList<SessionSummary> List(int limit = 50)
    {
        return Files()
            .OrderByDescending(f => f.LastWriteTimeUtc)
            .Select(Load)
            .Where(d => d is not null)
            .Take(Math.Clamp(limit, 1, 200))
            .Select(d => d!.Summary)
            .ToList();
    }

    public SessionDetail? Get(string id) => Find(id) is { } f ? Load(f) : null;

    public string? CwdOf(string id) => Get(id)?.Summary.Cwd is { Length: > 0 } cwd ? cwd : null;

    private FileInfo? Find(string id)
    {
        if (!IsValidId(id)) return null;
        return Files().FirstOrDefault(f => string.Equals(Path.GetFileNameWithoutExtension(f.Name), id, StringComparison.OrdinalIgnoreCase));
    }

    private IEnumerable<FileInfo> Files()
    {
        if (!Directory.Exists(projectsDir)) return [];
        // Top-level session files only: sub-agent transcripts live deeper and are not conversations of their own.
        return new DirectoryInfo(projectsDir)
            .EnumerateDirectories()
            .SelectMany(d => d.EnumerateFiles("*.jsonl"))
            .Where(f => IsValidId(Path.GetFileNameWithoutExtension(f.Name)));
    }

    private SessionDetail? Load(FileInfo file)
    {
        var key = file.FullName;
        if (_cache.TryGetValue(key, out var hit) && hit.Mtime == file.LastWriteTimeUtc) return hit.Detail;

        SessionDetail? detail;
        try
        {
            using var stream = new FileStream(file.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(stream);
            detail = SessionParser.Parse(Path.GetFileNameWithoutExtension(file.Name), ReadLines(reader));
        }
        catch (Exception)
        {
            return null; // one unreadable or odd file must not break the whole history
        }

        _cache[key] = (file.LastWriteTimeUtc, detail);
        return detail;
    }

    private static IEnumerable<string> ReadLines(StreamReader reader)
    {
        while (reader.ReadLine() is { } line) yield return line;
    }
}
