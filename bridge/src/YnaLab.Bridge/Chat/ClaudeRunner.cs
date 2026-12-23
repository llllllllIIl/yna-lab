using System.Diagnostics;

namespace YnaLab.Bridge.Chat;

/// <summary>
/// Runs `claude -p` with stream-json output. The prompt goes in on stdin, never on a command line,
/// so no shell ever sees what the phone sent.
/// </summary>
public sealed class ClaudeRunner(BridgeOptions options, McpSecret mcpSecret, ILogger<ClaudeRunner> log) : IClaudeRunner
{
    public static readonly string[] AllowedTools = ["Read", "Glob", "Grep"];

    /// <summary>After its answer Claude Code closes in some seconds. A program that it opened can keep its output open for ever.</summary>
    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(10);

    public async Task RunAsync(ClaudeRun run, Func<ChatEvent, Task> onEvent, CancellationToken ct)
    {
        var (exe, prefixArgs) = ClaudeLocator.Find(options.ClaudePath)
            ?? throw new InvalidOperationException("Claude Code non è installato su questo PC.");
        Directory.CreateDirectory(run.WorkingDir);

        var psi = new ProcessStartInfo(exe)
        {
            WorkingDirectory = run.WorkingDir,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true,
            StandardOutputEncoding = System.Text.Encoding.UTF8,
            StandardInputEncoding = new System.Text.UTF8Encoding(false),
        };
        foreach (var a in prefixArgs) psi.ArgumentList.Add(a);
        foreach (var a in BuildArgs(run)) psi.ArgumentList.Add(a);

        using var process = Process.Start(psi) ?? throw new InvalidOperationException("Impossibile avviare Claude Code.");
        await using var kill = ct.Register(() =>
        {
            try { if (!process.HasExited) process.Kill(entireProcessTree: true); } catch { }
        });

        _ = Task.Run(async () =>
        {
            while (await process.StandardError.ReadLineAsync() is { } err) log.LogInformation("claude: {Line}", err);
        });

        await process.StandardInput.WriteAsync(run.Prompt);
        process.StandardInput.Close();

        var finished = false;
        var output = new RunOutput(TimeProvider.System);
        using var enough = CancellationTokenSource.CreateLinkedTokenSource(ct);
        try
        {
            while (await process.StandardOutput.ReadLineAsync(ct).AsTask().WaitAsync(enough.Token) is { } line)
            {
                foreach (var ev in output.Read(line))
                {
                    if (ev is Finished)
                    {
                        finished = true;
                        enough.CancelAfter(Patience);
                    }
                    await onEvent(ev);
                }
            }
            await process.WaitForExitAsync(enough.Token);
        }
        catch (OperationCanceledException) when (finished && !ct.IsCancellationRequested)
        {
            try { process.Kill(); } // only Claude: what it opened is the user's
            catch (InvalidOperationException) { }
            return;
        }
        ct.ThrowIfCancellationRequested();
        if (!finished)
            throw new InvalidOperationException($"Claude Code si è chiuso senza rispondere (codice {process.ExitCode}).");
    }

    /// <summary>Arguments after the executable. Permission requests go to the bridge's MCP "approve" tool.</summary>
    public IEnumerable<string> BuildArgs(ClaudeRun run)
    {
        var mcpConfig = new System.Text.Json.Nodes.JsonObject
        {
            ["mcpServers"] = new System.Text.Json.Nodes.JsonObject
            {
                ["ynalab"] = new System.Text.Json.Nodes.JsonObject
                {
                    ["type"] = "http",
                    ["url"] = $"http://127.0.0.1:{options.Port}/mcp",
                    ["headers"] = new System.Text.Json.Nodes.JsonObject { [McpSecret.Header] = mcpSecret.Value },
                },
            },
        };

        yield return "-p";
        yield return "--output-format";
        yield return "stream-json";
        yield return "--verbose";
        // Not those of the project where a chat goes on: they could allow commands without asking the phone.
        yield return "--setting-sources";
        yield return "user";
        yield return "--allowedTools";
        yield return string.Join(",", CallModes.FreeTool(run.Mode) is { } free ? [.. AllowedTools, free] : AllowedTools);
        if (CallModes.SystemPrompt(run.Mode) is { } callPrompt)
        {
            yield return "--append-system-prompt";
            yield return run.Mode == CallMode.Pc
                ? $"{callPrompt} L'utente sta guardando lo schermo {run.Screen}: usa quello, salvo indicazioni diverse."
                : callPrompt;
        }
        yield return "--mcp-config";
        yield return mcpConfig.ToJsonString();
        yield return "--permission-prompt-tool";
        yield return "mcp__ynalab__approve";
        if (run.ResumeSessionId is { } id)
        {
            yield return "--resume";
            yield return id;
            if (run.InCopy) yield return "--fork-session";
        }
    }
}

public static class ClaudeLocator
{
    /// <summary>
    /// Finds Claude Code without going through a shell: claude.exe on PATH or in ~/.local/bin,
    /// otherwise node + the npm package's cli.js. Returns null if none exists, or if the configured path does not.
    /// </summary>
    public static (string Exe, string[] PrefixArgs)? Find(string configured, string? pathVar = null, string? home = null, string? appData = null)
    {
        if (Path.IsPathRooted(configured)) return File.Exists(configured) ? (configured, []) : null;

        pathVar ??= Environment.GetEnvironmentVariable("PATH") ?? "";
        home ??= Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        appData ??= Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        var dirs = pathVar.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

        foreach (var d in dirs.Append(Path.Combine(home, ".local", "bin")))
        {
            var exe = Path.Combine(d, "claude.exe");
            if (File.Exists(exe)) return (exe, []);
        }

        var package = Path.Combine(appData, "npm", "node_modules", "@anthropic-ai", "claude-code");
        var npmExe = Path.Combine(package, "bin", "claude.exe");
        if (File.Exists(npmExe)) return (npmExe, []);

        var cli = Path.Combine(package, "cli.js");
        if (File.Exists(cli))
        {
            foreach (var d in dirs)
            {
                var node = Path.Combine(d, "node.exe");
                if (File.Exists(node)) return (node, [cli]);
            }
        }
        return null;
    }
}
