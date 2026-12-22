using System.Diagnostics;
using System.Threading.Channels;
using Microsoft.Extensions.Logging.Abstractions;
using YnaLab.Bridge.Call;
using YnaLab.Bridge.Chat;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Tests.Call;

/// <summary>The engine with a real process that follows a script (tests/FakeClaude).</summary>
public sealed class ClaudeLauncherTests : IAsyncLifetime
{
    private const string Ready = """{"type":"control_response","response":{"subtype":"success","request_id":"init","response":{}}}""";
    private const string Init = """{"type":"system","subtype":"init","session_id":"$session","claude_code_version":"0"}""";
    private const string Done = """{"type":"result","subtype":"success","is_error":false,"result":"","session_id":"$session"}""";
    private const string Aborted = """{"type":"result","subtype":"error_during_execution","is_error":true}""";
    private const string Tool = """{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"PowerShell","input":{}}]}}""";

    private readonly string _folder = Directory.CreateTempSubdirectory("ynalab-launcher").FullName;
    private readonly Channel<CallEvent> _events = Channel.CreateUnbounded<CallEvent>();
    private readonly ClaudeLauncher _launcher;
    private readonly CallSession _session;

    private sealed class Own : IOwnSessions
    {
        public void Add(string sessionId) { }
        public bool Contains(string sessionId) => false;
    }

    public ClaudeLauncherTests()
    {
        var options = new BridgeOptions { WorkspaceDir = _folder, ClaudePath = Path.Combine(AppContext.BaseDirectory, "FakeClaude.exe"), Port = 5999 };
        _launcher = new ClaudeLauncher(options, new McpSecret("il-segreto"));
        _session = new CallSession(_launcher, new Own(), TimeProvider.System, "smart", NullLogger.Instance) { Sink = e => _events.Writer.TryWrite(e) };
    }

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync()
    {
        await _session.DisposeAsync();
        _launcher.Dispose();
        try { Directory.Delete(_folder, true); } catch (IOException) { }
    }

    private static string Text(string text) =>
        """{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"…"}}}""".Replace("…", text);

    private void Script(params string[] steps) => File.WriteAllLines(Path.Combine(_folder, "script.txt"), ["wait initialize", Ready, .. steps]);
    private void ScriptWhenResumed(params string[] steps) => File.WriteAllLines(Path.Combine(_folder, "script-resume.txt"), ["wait initialize", Ready, .. steps]);

    private List<string> Seen()
    {
        using var reader = new StreamReader(new FileStream(Path.Combine(_folder, "seen.txt"), FileMode.Open, FileAccess.Read, FileShare.ReadWrite));
        return reader.ReadToEnd().Split("\r\n", StringSplitOptions.RemoveEmptyEntries).ToList();
    }

    private async Task<T> Next<T>() where T : CallEvent
    {
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        return Assert.IsType<T>(await _events.Reader.ReadAsync(limit.Token));
    }

    [Fact]
    public async Task Two_turns_an_approval_and_a_broken_line()
    {
        Script(
            "wait \"user\"", Init, Text("Ciò che è già fatto."), Done,
            "wait \"user\"", "{\"type\":\"stream_ev", """{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"PowerShell","input":{"command":"mkdir a"}}}""",
            "wait \"allow\"", Text("Fatto."), Done);
        _session.Say("Perché è così?");
        Assert.Equal("Ciò che è già fatto.", (await Next<TextPiece>()).Text);
        await Next<TurnEnded>();
        _session.Say("Crea una cartella");
        Assert.Equal("mkdir a", (await Next<ApprovalWanted>()).Input.GetProperty("command").GetString());
        _session.Answer("r1", true, [], null);
        Assert.Equal("Fatto.", (await Next<TextPiece>()).Text);
        await Next<TurnEnded>();
        Assert.Contains(Seen(), l => l.StartsWith("in ") && l.Contains("Perch"));
        Assert.Single(Seen(), l => l.StartsWith("pid"));
    }

    [Fact]
    public async Task Starts_lean_without_the_variables_of_another_claude_and_without_secrets_in_sight()
    {
        Environment.SetEnvironmentVariable("CLAUDECODE", "1");
        Environment.SetEnvironmentVariable("ANTHROPIC_MODEL", "x");
        try
        {
            Script();
            _session.Warm();
            await _session.Warmed.WaitAsync(TimeSpan.FromSeconds(30));
        }
        finally
        {
            Environment.SetEnvironmentVariable("CLAUDECODE", null);
            Environment.SetEnvironmentVariable("ANTHROPIC_MODEL", null);
        }
        var seen = Seen();
        Assert.DoesNotContain("env CLAUDECODE", seen);
        Assert.DoesNotContain("env ANTHROPIC_MODEL", seen);
        Assert.Contains("env CLAUDE_CODE_USE_POWERSHELL_TOOL", seen);
        Assert.Contains("env YNALAB_MCP", seen);
        Assert.Contains("env YNALAB_CALL", seen);

        var arguments = seen.Where(l => l.StartsWith("arg ")).Select(l => l[4..]).ToList();
        Assert.DoesNotContain(arguments, a => a.Contains("il-segreto") || a.Contains(_session.Key));
        string After(string name) => arguments[arguments.IndexOf(name) + 1];
        Assert.Equal("opus", After("--model"));
        Assert.Equal("", After("--setting-sources"));
        Assert.Equal("stdio", After("--permission-prompt-tool"));
        Assert.Contains("http://127.0.0.1:5999/mcp", After("--mcp-config"));
        Assert.Contains("Read(~/.claude/**)", After("--settings"));
        Assert.Contains("mcp__ynalab__chats_list", After("--allowedTools"));
        Assert.DoesNotContain("chat_send", After("--allowedTools"));
        Assert.StartsWith("Sei Claude, al telefono", After("--system-prompt"));
        Assert.True(Guid.TryParse(After("--session-id"), out _));
    }

    [Fact]
    public async Task A_claude_code_that_cannot_ask_with_its_own_lines_asks_with_the_tool_of_the_bridge()
    {
        File.WriteAllLines(Path.Combine(_folder, "script.txt"), ["refuse stdio", "wait initialize", Ready, "wait \"user\"", Text("Eccomi."), Done]);
        _session.Say("Ci sei?");
        Assert.Equal("Eccomi.", (await Next<TextPiece>()).Text);
        Assert.Equal(["arg stdio", "arg mcp__ynalab__call_approve"], Seen().Where((l, i) => i > 0 && Seen()[i - 1] == "arg --permission-prompt-tool"));
    }

    [Fact]
    public async Task An_interrupt_and_then_another_turn()
    {
        Script(
            "wait \"user\"", Init, Text("C'era una volta"),
            "wait \"interrupt\"", """{"type":"control_response","response":{"subtype":"success","request_id":"$id","response":{"cancelled":[]}}}""", Aborted,
            "wait \"user\"", Text("Va bene."), Done);
        _session.Say("Raccontami una storia");
        await Next<TextPiece>();
        var turn = _session.Say("Basta");
        var answer = await Next<TextPiece>();
        Assert.Equal((turn, "Va bene."), (answer.Turn, answer.Text));
    }

    [Fact]
    public async Task A_crash_during_a_tool_is_followed_by_the_same_conversation()
    {
        Script("wait \"user\"", Init, Tool, "exit 3");
        ScriptWhenResumed("wait \"user\"", Text("Riprendo."), Done);
        _session.Say("Sposta le foto");
        Assert.NotNull((await Next<TurnEnded>()).Failure);
        _session.Say("Sì");
        Assert.Equal("Riprendo.", (await Next<TextPiece>()).Text);
        var ids = Seen();
        Assert.Equal(ids[ids.IndexOf("arg --session-id") + 1], ids[ids.IndexOf("arg --resume") + 1]);
    }

    [Fact]
    public async Task Killing_ends_the_command_that_was_running_but_not_the_programs_opened_for_the_user()
    {
        File.WriteAllText(Path.Combine(_folder, "window.vbs"), "WScript.Sleep 60000");
        Script(
            $"run {Path.Combine(Environment.SystemDirectory, "PING.EXE")} -n 60 127.0.0.1",
            $"run {Path.Combine(Environment.SystemDirectory, "wscript.exe")} //B window.vbs",
            Text("pronto"), "hang");
        var claude = _launcher.Start(new ClaudeStart(Guid.NewGuid().ToString(), false, "fast", "k"));
        claude.Write(ClaudeLine.Initialize());
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        while (!(await claude.Lines.ReadAsync(limit.Token)).Contains("pronto")) { }

        var children = Seen().Where(l => l.StartsWith("child ")).Select(l => int.Parse(l[6..])).ToList();
        using var command = Process.GetProcessById(children[0]);
        using var program = Process.GetProcessById(children[1]);
        try
        {
            claude.Kill();
            await command.WaitForExitAsync(limit.Token);
            Assert.False(program.HasExited);
            await claude.Lines.Completion.WaitAsync(limit.Token);
        }
        finally
        {
            program.Kill();
            if (!command.HasExited) command.Kill();
        }
    }

    [Fact]
    public async Task When_the_bridge_ends_claude_ends_too_and_the_programs_of_the_user_stay()
    {
        File.WriteAllText(Path.Combine(_folder, "window.vbs"), "WScript.Sleep 60000");
        Script($"run {Path.Combine(Environment.SystemDirectory, "wscript.exe")} //B window.vbs", Text("pronto"), "hang");
        var claude = _launcher.Start(new ClaudeStart(Guid.NewGuid().ToString(), false, "fast", "k"));
        claude.Write(ClaudeLine.Initialize());
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        while (!(await claude.Lines.ReadAsync(limit.Token)).Contains("pronto")) { }
        using var process = Process.GetProcessById(int.Parse(Seen().Single(l => l.StartsWith("pid "))[4..]));
        using var program = Process.GetProcessById(int.Parse(Seen().Single(l => l.StartsWith("child "))[6..]));
        try
        {
            _launcher.Dispose(); // what Windows does when the bridge disappears
            await process.WaitForExitAsync(limit.Token);
            Assert.False(program.HasExited);
        }
        finally
        {
            program.Kill();
        }
    }

    [Fact]
    public void Without_claude_it_says_what_is_missing()
    {
        using var launcher = new ClaudeLauncher(new BridgeOptions { WorkspaceDir = _folder, ClaudePath = Path.Combine(_folder, "claude.exe") }, new McpSecret("x"));
        Assert.Throws<ClaudeMissingException>(() => launcher.Start(new ClaudeStart("a", false, "smart", "k")));
    }
}
