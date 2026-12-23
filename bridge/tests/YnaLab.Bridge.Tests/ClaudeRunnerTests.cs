using Microsoft.Extensions.Logging.Abstractions;
using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Tests;

/// <summary>The old chat with a claude.exe that follows a script (see tests/FakeClaude).</summary>
public sealed class ClaudeRunnerTests : IDisposable
{
    private readonly string _folder = Path.Combine(Path.GetTempPath(), "ynalab-tests", Guid.NewGuid().ToString("N"));

    public ClaudeRunnerTests() => Directory.CreateDirectory(_folder);

    public void Dispose()
    {
        try { Directory.Delete(_folder, true); } catch (IOException) { }
    }

    private async Task<List<ChatEvent>> RunAsync(params string[] script)
    {
        File.WriteAllLines(Path.Combine(_folder, "script.txt"), script);
        var options = new BridgeOptions { ClaudePath = Path.Combine(AppContext.BaseDirectory, "FakeClaude.exe"), WorkspaceDir = _folder };
        var events = new List<ChatEvent>();
        await new ClaudeRunner(options, new McpSecret("x"), NullLogger<ClaudeRunner>.Instance).RunAsync(
            new ClaudeRun("Ciao", null, _folder),
            e => { events.Add(e); return Task.CompletedTask; },
            CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(60));
        return events;
    }

    private const string Hello = """{"type":"assistant","message":{"role":"assistant","model":"opus","content":[{"type":"text","text":"Ciao!"}]}}""";
    private const string Done = """{"type":"result","subtype":"success","is_error":false,"result":"Ciao!","session_id":"s1"}""";

    [Theory]
    [InlineData("authentication_failed", 401, "Claude sul PC ha perso l'accesso. Aprilo e accedi di nuovo.")]
    [InlineData("rate_limit", 429, "Hai finito l'uso di Claude per ora. Riprova più tardi.")]
    [InlineData("server_error", 529, "Il PC non riesce a raggiungere Claude. Riprova tra un attimo.")]
    public async Task An_error_becomes_one_sentence_in_italian(string error, int status, string sentence)
    {
        var events = await RunAsync(
            $$$"""{"type":"assistant","error":"{{{error}}}","message":{"role":"assistant","model":"<synthetic>","content":[{"type":"text","text":"Failed. API Error: {{{status}}}"}]}}""",
            $$$"""{"type":"result","subtype":"success","is_error":true,"api_error_status":{{{status}}},"result":"Failed. API Error: {{{status}}}","session_id":"s1"}""");
        Assert.Equal([new AssistantText(sentence), new Finished("s1", true)], events);
    }

    [Fact]
    public async Task What_claude_code_writes_by_itself_is_not_an_answer()
    {
        const string synthetic = """{"type":"assistant","message":{"role":"assistant","model":"<synthetic>","content":[{"type":"text","text":"No response requested."}]}}""";
        Assert.Equal([new AssistantText("Ciao!"), new Finished("s1", false)], await RunAsync(Hello, synthetic, Done));
        Assert.Equal([new AssistantText("Qualcosa è andato storto. Me lo ripeti?"), new Finished("s1", true)], await RunAsync(synthetic, Done));
    }

    [Fact]
    public async Task A_claude_that_has_answered_and_does_not_close_is_not_waited_for()
    {
        Assert.Equal([new AssistantText("Ciao!"), new Finished("s1", false)], await RunAsync(Hello, Done, "hang"));
    }

    /// <summary>A chat goes on in the folder of its project: the settings found there could allow commands without asking the phone.</summary>
    [Fact]
    public void The_settings_of_a_project_are_not_read()
    {
        var arguments = new ClaudeRunner(new BridgeOptions(), new McpSecret("x"), NullLogger<ClaudeRunner>.Instance).BuildArgs(new ClaudeRun("Ciao", "s1", _folder)).ToList();
        Assert.Equal("user", arguments[arguments.IndexOf("--setting-sources") + 1]);
    }
}
