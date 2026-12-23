using System.Diagnostics;
using System.Text;
using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Chats;

/// <summary>Starts Claude Code for the replies. The tests put a pretend one here.</summary>
internal interface IClaudeStarter
{
    /// <summary>Throws <see cref="InvalidOperationException"/> if Claude cannot be started.</summary>
    IClaudeProcess Start(IReadOnlyList<string> args, string folder);
}

internal interface IClaudeProcess : IDisposable
{
    int Pid { get; }
    Task WriteLineAsync(string line, CancellationToken ct);

    /// <summary>Nothing more to say: Claude finishes what it is doing and closes.</summary>
    void EndInput();

    /// <summary>The next line of the answer, or null when Claude has closed.</summary>
    Task<string?> ReadLineAsync(CancellationToken ct);

    void Kill();
}

/// <summary>What the phone sent goes in on stdin, never on a command line: no shell ever sees it.</summary>
internal sealed class ClaudeStarter(BridgeOptions options, ILogger<ClaudeStarter> log) : IClaudeStarter
{
    public IClaudeProcess Start(IReadOnlyList<string> args, string folder)
    {
        var (exe, first) = ClaudeLocator.Find(options.ClaudePath) ?? throw new InvalidOperationException("Claude Code is not installed.");
        var start = new ProcessStartInfo(exe)
        {
            WorkingDirectory = folder,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true,
            StandardInputEncoding = new UTF8Encoding(false),
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };
        foreach (var arg in first.Concat(args)) start.ArgumentList.Add(arg);
        // A bridge started from inside Claude (during development) would pass on that session's own settings.
        foreach (var name in start.Environment.Keys.Where(IsOfAnotherSession).ToList()) start.Environment.Remove(name);

        try
        {
            var process = Process.Start(start) ?? throw new InvalidOperationException("Claude Code did not start.");
            process.ErrorDataReceived += (_, line) =>
            {
                if (!string.IsNullOrWhiteSpace(line.Data)) log.LogInformation("claude: {Line}", line.Data);
            };
            process.BeginErrorReadLine();
            return new Running(process);
        }
        catch (System.ComponentModel.Win32Exception e)
        {
            throw new InvalidOperationException("Claude Code did not start.", e);
        }
    }

    private static bool IsOfAnotherSession(string name) =>
        name.StartsWith("CLAUDE", StringComparison.OrdinalIgnoreCase) || name.StartsWith("ANTHROPIC", StringComparison.OrdinalIgnoreCase);

    private sealed class Running(Process process) : IClaudeProcess
    {
        public int Pid { get; } = process.Id;

        public async Task WriteLineAsync(string line, CancellationToken ct)
        {
            await process.StandardInput.WriteAsync((line + "\n").AsMemory(), ct);
            await process.StandardInput.FlushAsync(ct);
        }

        public void EndInput() => process.StandardInput.Close();

        public async Task<string?> ReadLineAsync(CancellationToken ct)
        {
            if (await process.StandardOutput.ReadLineAsync(ct) is { } line) return line;
            await process.WaitForExitAsync(ct); // it stops writing a moment before it has really closed
            return null;
        }

        public void Kill()
        {
            try { process.Kill(entireProcessTree: true); }
            catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { } // already closed
        }

        public void Dispose() => process.Dispose();
    }
}
