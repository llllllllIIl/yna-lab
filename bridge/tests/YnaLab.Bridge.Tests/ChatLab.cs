using System.Collections.Concurrent;
using System.Net.Http.Json;
using System.Text.Json;
using System.Threading.Channels;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Chat;
using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Events;
using YnaLab.Bridge.Media;

namespace YnaLab.Bridge.Tests;

/// <summary>A bridge with invented chats: the clock, the processes, Claude and the user are all pretend.</summary>
internal sealed class ChatLab : IDisposable
{
    public static readonly DateTimeOffset Start = new(2026, 12, 22, 9, 0, 0, TimeSpan.Zero);
    private HttpClient? _http;
    private int _pid = 100, _writes;

    /// <param name="root">The folder of a bridge that ran before: it is not deleted at the end.</param>
    /// <param name="follows">The bridge looks by itself, as it does for real; otherwise the test says when.</param>
    public ChatLab(string? root = null, bool follows = false)
    {
        App = new TestApp(s =>
        {
            s.AddSingleton<TimeProvider>(Time);
            s.AddSingleton<IProcesses>(Processes);
            s.AddSingleton<IClaudeStarter>(Claude);
            s.AddSingleton<IClaudeRunner>(Runner);
            s.AddSingleton<IUserPresence>(User);
            s.AddSingleton<IChatOpener>(Opener);
            s.AddSingleton<IPcState>(Pc);
            if (follows) s.FollowChanges();
        }, root: root);
    }

    public TestApp App { get; }
    public FakeTimeProvider Time { get; } = new(Start);
    public FakeProcesses Processes { get; } = new();
    public FakeClaude Claude { get; } = new();
    public FakeRunner Runner { get; } = new();
    public FakeUser User { get; } = new();
    public FakeOpener Opener { get; } = new();
    public FakePc Pc { get; } = new();
    public HttpClient Http => _http ??= App.CreateAuthorizedClient();
    public T Get<T>() where T : notnull => App.Services.GetRequiredService<T>();
    public ChatCatalog Catalog => Get<ChatCatalog>();

    public ChatFile Chat(string cwd = @"C:\Lavori\Rendering", string? id = null, string entrypoint = "claude-desktop") =>
        new(App.Options.ClaudeProjectsDir, id, cwd, Time.GetUtcNow(), entrypoint);

    /// <summary>A chat in a folder that exists, so that Claude can go on with it.</summary>
    public ChatFile ChatInRealFolder(string name = "lavoro") => Chat(Directory.CreateDirectory(Path.Combine(App.Root, name)).FullName);

    /// <summary>Lets time pass for everybody, then looks at the chats.</summary>
    public async Task AfterAsync(double seconds, params ChatFile[] files)
    {
        Time.Advance(TimeSpan.FromSeconds(seconds));
        foreach (var file in files) file.Now = Time.GetUtcNow();
        await LookAsync();
    }

    public Task LookAsync() => Get<ChatMonitor>().TickAsync();

    public Session Open(ChatFile chat, string status = "busy", string entrypoint = "claude-desktop", string? waitingFor = null)
    {
        var session = new Session(this, ++_pid, chat.Id, entrypoint);
        session.Is(status, waitingFor);
        return session;
    }

    public async Task<JsonElement> GetJsonAsync(string path) => await Http.GetFromJsonAsync<JsonElement>(path);

    public void Dispose()
    {
        _http?.Dispose();
        App.Dispose();
    }

    /// <summary>One Claude running on the PC, with its file in ~/.claude/sessions.</summary>
    public sealed class Session(ChatLab lab, int pid, string chatId, string entrypoint)
    {
        public const string DesktopId = "local_0a1b2c3d-0000-4000-8000-000000000001";
        private const long Started = 134_000_000_000_000_000;

        public int Pid => pid;
        public string Inbox { get; init; } = $@"\\.\pipe\LOCAL\cc-msg-{pid}";
        private string File => Path.Combine(lab.App.Options.ClaudeSessionsDir, $"{pid}.json");

        public void Is(string status, string? waitingFor = null)
        {
            lab.Processes.Running[pid] = Started;
            Directory.CreateDirectory(lab.App.Options.ClaudeSessionsDir);
            System.IO.File.WriteAllText(File, JsonSerializer.Serialize(new
            {
                pid,
                sessionId = chatId,
                procStart = $"{Started}",
                entrypoint,
                hostSessionId = entrypoint == "claude-desktop" ? DesktopId : null,
                messagingSocketPath = Inbox,
                status,
                waitingFor,
                statusUpdatedAt = lab.Time.GetUtcNow().ToUnixTimeMilliseconds(),
            }));
            // The disk writes the time in steps: two changes in a row could look like one.
            System.IO.File.SetLastWriteTimeUtc(File, DateTime.UtcNow.AddSeconds(++lab._writes));
        }

        /// <summary>Killed: the file stays behind.</summary>
        public void Dies() => lab.Processes.Running.TryRemove(pid, out _);

        public void Closes()
        {
            Dies();
            System.IO.File.Delete(File);
        }
    }
}

internal sealed class FakeProcesses : IProcesses
{
    public ConcurrentDictionary<int, long> Running { get; } = new();
    public bool IsRunning(int pid, long startedFileTimeUtc) => Running.TryGetValue(pid, out var started) && started == startedFileTimeUtc;
}

internal sealed class FakeUser : IUserPresence
{
    public bool IsThere { get; set; }
    public bool IsLookingAtClaude() => IsThere;
}

internal sealed class FakeOpener : IChatOpener
{
    public List<string> Opened { get; } = [];
    public void Open(string desktopId) => Opened.Add(desktopId);
}

internal sealed class FakePc : IPcState
{
    public MediaState? Playing { get; set; }
    public int Volume { get; set; } = 40;
    public bool IsBroken { get; set; }
    object? IPcState.Status() => IsBroken ? throw new InvalidOperationException("rotto") : new { cpu = 12.0 };
    Task<MediaState?> IPcState.MediaAsync() => IsBroken ? throw new InvalidOperationException("rotto") : Task.FromResult(Playing);
    int? IPcState.Volume() => IsBroken ? throw new InvalidOperationException("rotto") : Volume;
}

/// <summary>Claude Code as the bridge sees it: what it was started with, what it was told, and the lines that the test makes it say.</summary>
internal sealed class FakeClaude : IClaudeStarter
{
    public List<Running> Started { get; } = [];
    public bool IsMissing { get; set; }
    public Action<Running>? OnStart { get; set; }

    public IClaudeProcess Start(IReadOnlyList<string> args, string folder)
    {
        if (IsMissing) throw new InvalidOperationException("manca");
        var running = new Running(9000 + Started.Count, args, folder);
        Started.Add(running);
        OnStart?.Invoke(running);
        return running;
    }

    internal sealed class Running(int pid, IReadOnlyList<string> args, string folder) : IClaudeProcess
    {
        private readonly Channel<string> _output = Channel.CreateUnbounded<string>();
        private readonly TaskCompletionSource _inputEnded = new(TaskCreationOptions.RunContinuationsAsynchronously);

        public int Pid => pid;
        public IReadOnlyList<string> Args => args;
        public string Folder => folder;
        public List<string> Told { get; } = [];
        public bool IsKilled { get; private set; }
        public Task InputEnded => _inputEnded.Task;
        public Action<string>? OnLine { get; set; }

        /// <summary>When set, Claude has not begun to read what it is told.</summary>
        public Task Reading { get; set; } = Task.CompletedTask;

        public string ValueOf(string option) => args[args.ToList().IndexOf(option) + 1];
        public JsonElement Message(int index) => JsonDocument.Parse(Told[index]).RootElement;

        public void Say(object line) => _output.Writer.TryWrite(JsonSerializer.Serialize(line));
        public void Result() => Say(new { type = "result", subtype = "success" });
        public void Close() => _output.Writer.TryComplete();

        public Task WriteLineAsync(string line, CancellationToken ct)
        {
            Told.Add(line);
            OnLine?.Invoke(line);
            return Reading;
        }

        /// <summary>True when the bridge has taken every line said until now.</summary>
        public bool IsHeard => _output.Reader.Count == 0;

        public void EndInput() => _inputEnded.TrySetResult();

        public async Task<string?> ReadLineAsync(CancellationToken ct)
        {
            try { return await _output.Reader.ReadAsync(ct); }
            catch (ChannelClosedException) { return null; }
        }

        public void Kill()
        {
            IsKilled = true;
            Close();
        }

        public void Dispose() { }
    }
}
