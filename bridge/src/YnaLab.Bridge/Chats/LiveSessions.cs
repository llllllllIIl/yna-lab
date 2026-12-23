using System.Collections.Concurrent;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Win32.SafeHandles;

namespace YnaLab.Bridge.Chats;

/// <summary>One running Claude, as it describes itself in ~/.claude/sessions/&lt;pid&gt;.json.</summary>
internal sealed partial record LiveSession(
    int Pid, string SessionId, string? Status, DateTimeOffset? StatusSince, string? WaitingFor, string? Entrypoint, string? HostSessionId, string? InboxPath)
{
    public bool IsBusy => Status == "busy";
    public bool IsWaiting => Status == "waiting";

    /// <summary>The id that the Claude desktop app gives to its window for this chat. It ends in a link, so its form is checked.</summary>
    public string? DesktopId => Entrypoint == "claude-desktop" && HostSessionId is not null && DesktopIdForm().IsMatch(HostSessionId) ? HostSessionId : null;

    [GeneratedRegex(@"\Alocal_[0-9a-fA-F-]{8,64}\z")]
    private static partial Regex DesktopIdForm();
}

internal interface IProcesses
{
    /// <summary>True if that process is running and is the same one: Windows gives old numbers to new processes.</summary>
    bool IsRunning(int pid, long startedFileTimeUtc);
}

/// <summary>
/// Which chats are open now and what they are doing. A Claude that was killed leaves its file behind saying "busy",
/// so a file counts only while its process is alive. The .key files next to these are never touched.
/// </summary>
internal sealed class LiveSessions(BridgeOptions options, IProcesses processes, ILogger<LiveSessions> log)
{
    private readonly ConcurrentDictionary<string, (DateTime Written, LiveSession? Session, long Started)> _files = new(StringComparer.OrdinalIgnoreCase);
    private const long LastMoment = 253_402_300_800_000; // the year 10000, in milliseconds
    private volatile IReadOnlyList<LiveSession> _all = [];

    /// <summary>The Claude that has this chat open, leaving out one started by the bridge. If there are two, the one at work tells more.</summary>
    public LiveSession? Find(string chatId, int? exceptPid = null) =>
        _all.Where(s => s.Pid != exceptPid && string.Equals(s.SessionId, chatId, StringComparison.OrdinalIgnoreCase))
            .OrderByDescending(s => s.IsBusy || s.IsWaiting).ThenByDescending(s => s.StatusSince).FirstOrDefault();

    public void Refresh()
    {
        List<LiveSession> all = [];
        try
        {
            string[] files = Directory.Exists(options.ClaudeSessionsDir) ? Directory.GetFiles(options.ClaudeSessionsDir, "*.json") : [];
            foreach (var path in files)
                if (Read(path) is { } session) all.Add(session);
            foreach (var gone in _files.Keys.Except(files)) _files.TryRemove(gone, out _);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            log.LogDebug("The open chats could not be listed: {Reason}", e.Message);
            return;
        }
        _all = all;
    }

    private LiveSession? Read(string path)
    {
        var written = File.GetLastWriteTimeUtc(path);
        if (!_files.TryGetValue(path, out var known) || known.Written != written)
        {
            try
            {
                using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                using var json = JsonDocument.Parse(stream);
                var (session, started) = Parse(json.RootElement);
                _files[path] = known = (written, session, started);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException)
            {
                // Caught while it was being written: until the next look, what it said before.
            }
        }
        return known.Session is { } live && processes.IsRunning(live.Pid, known.Started) ? live : null;
    }

    private static (LiveSession? Session, long Started) Parse(JsonElement root)
    {
        if (root.ValueKind != JsonValueKind.Object || Text("sessionId") is not { } id) return default;
        if (!root.TryGetProperty("pid", out var pid) || pid.ValueKind != JsonValueKind.Number || !pid.TryGetInt32(out var number)) return default;
        if (!long.TryParse(Text("procStart"), NumberStyles.None, CultureInfo.InvariantCulture, out var started)) return default;
        DateTimeOffset? since = root.TryGetProperty("statusUpdatedAt", out var at) && at.ValueKind == JsonValueKind.Number && at.TryGetInt64(out var ms) && ms is >= 0 and < LastMoment
            ? DateTimeOffset.FromUnixTimeMilliseconds(ms) : null;
        return (new LiveSession(number, id, Text("status"), since, Text("waitingFor"), Text("entrypoint"), Text("hostSessionId"), Text("messagingSocketPath")), started);

        string? Text(string name) => root.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
    }
}

internal sealed partial class WindowsProcesses : IProcesses
{
    private const uint QueryLimitedInformation = 0x1000, StillActive = 259;

    public bool IsRunning(int pid, long startedFileTimeUtc)
    {
        using var process = OpenProcess(QueryLimitedInformation, false, pid);
        return !process.IsInvalid
            && GetExitCodeProcess(process, out var exit) && exit == StillActive
            && GetProcessTimes(process, out var created, out _, out _, out _) && created == startedFileTimeUtc;
    }

    [LibraryImport("kernel32.dll", SetLastError = true)]
    private static partial SafeProcessHandle OpenProcess(uint access, [MarshalAs(UnmanagedType.Bool)] bool inherit, int pid);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetExitCodeProcess(SafeProcessHandle process, out uint code);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetProcessTimes(SafeProcessHandle process, out long created, out long exited, out long kernel, out long user);
}
