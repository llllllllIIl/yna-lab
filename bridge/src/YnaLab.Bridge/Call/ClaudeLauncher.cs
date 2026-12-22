using System.ComponentModel;
using System.Diagnostics;
using System.Text;
using System.Threading.Channels;
using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Call;

/// <summary>Starts the real claude, hidden, in the bridge's workspace.</summary>
internal sealed class ClaudeLauncher(BridgeOptions options, McpSecret secret) : IClaudeLauncher, IDisposable
{
    private readonly KillOnClose _job = new();

    /// <summary>
    /// "stdio" is how Anthropic's own kit receives the permission requests, but it is not documented: a Claude Code that
    /// refuses it is started with the tool of the bridge from then on.
    /// </summary>
    private volatile bool _askWithTool;

    public IClaudeProcess Start(ClaudeStart start)
    {
        var (exe, prefix) = ClaudeLocator.Find(options.ClaudePath) ?? throw new ClaudeMissingException();
        Directory.CreateDirectory(options.WorkspaceDir);
        var utf8 = new UTF8Encoding(false);
        var info = new ProcessStartInfo(exe)
        {
            WorkingDirectory = options.WorkspaceDir,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardInputEncoding = utf8,
            StandardOutputEncoding = utf8,
            StandardErrorEncoding = utf8,
            UseShellExecute = false,
            CreateNoWindow = true,
        };
        foreach (var argument in prefix.Concat(ClaudeCommand.Arguments(start, options.Port, _askWithTool))) info.ArgumentList.Add(argument);
        ClaudeCommand.Prepare(info.Environment, secret, start);

        var process = Process.Start(info) ?? throw new InvalidOperationException("claude did not start");
        try { _job.Add(process); }
        catch (Win32Exception)
        {
            process.Kill(); // never one that could be left behind
            throw;
        }
        return new RunningClaude(process, error => _askWithTool |= error.Contains("--permission-prompt-tool", StringComparison.Ordinal));
    }

    public void Dispose() => _job.Dispose();

    private sealed class RunningClaude : IClaudeProcess
    {
        private static readonly TimeSpan Patience = TimeSpan.FromSeconds(5);
        private const int KeptErrors = 50;

        private readonly Process _process;
        private readonly Channel<string> _lines = Channel.CreateUnbounded<string>(new() { SingleReader = true, SingleWriter = true });
        private readonly Channel<string> _input = Channel.CreateUnbounded<string>(new() { SingleReader = true });
        private readonly Action<string> _onError;
        private readonly TaskCompletionSource _allRead = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly TaskCompletionSource _errorsRead = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly Queue<string> _errors = new();

        public RunningClaude(Process process, Action<string> onError)
        {
            (_process, _onError) = (process, onError);
            // Reading a pipe holds its thread for the whole call: not one of the pool's.
            Run("claude output", ReadOutput);
            Run("claude errors", ReadErrors);
            _ = WriteInputAsync();
            _ = WatchExitAsync();
        }

        public ChannelReader<string> Lines => _lines.Reader;

        public IReadOnlyList<string> LastErrors
        {
            get { lock (_errors) return [.. _errors]; }
        }

        public void Write(string line) => _input.Writer.TryWrite(line);

        public async Task CloseAsync()
        {
            _input.Writer.TryComplete();
            try { await _process.WaitForExitAsync().WaitAsync(Patience); }
            catch (TimeoutException) { Kill(); }
        }

        public void Kill()
        {
            _input.Writer.TryComplete();
            try
            {
                if (_process.HasExited) return;
                var commands = ProcessTree.Commands(_process);
                foreach (var process in commands.Prepend(_process))
                {
                    try { process.Kill(); }
                    catch (Exception ex) when (ex is Win32Exception or InvalidOperationException) { /* already gone */ }
                }
                foreach (var command in commands) command.Dispose();
                _process.WaitForExit(Patience);
            }
            catch (InvalidOperationException) { /* already gone */ }
        }

        private static void Run(string name, Action work) => new Thread(() => work()) { IsBackground = true, Name = name }.Start();

        private void ReadOutput()
        {
            try
            {
                while (_process.StandardOutput.ReadLine() is { } line) _lines.Writer.TryWrite(line);
            }
            catch (IOException) { }
            _allRead.TrySetResult();
        }

        /// <summary>A program opened by Claude can keep the pipe open after claude is gone: the end of the output is not enough.</summary>
        private async Task WatchExitAsync()
        {
            await _process.WaitForExitAsync();
            await Task.WhenAny(Task.WhenAll(_allRead.Task, _errorsRead.Task), Task.Delay(TimeSpan.FromSeconds(1)));
            _lines.Writer.TryComplete();
        }

        private void ReadErrors()
        {
            try
            {
                while (_process.StandardError.ReadLine() is { } line)
                {
                    _onError(line);
                    lock (_errors)
                    {
                        _errors.Enqueue(line);
                        if (_errors.Count > KeptErrors) _errors.Dequeue();
                    }
                }
            }
            catch (IOException) { }
            _errorsRead.TrySetResult();
        }

        private async Task WriteInputAsync()
        {
            try
            {
                await foreach (var line in _input.Reader.ReadAllAsync())
                {
                    await _process.StandardInput.WriteAsync(line + "\n");
                    await _process.StandardInput.FlushAsync();
                }
                _process.StandardInput.Close();
            }
            catch (IOException)
            {
                // It is gone: the end of its output says so.
            }
        }
    }
}
