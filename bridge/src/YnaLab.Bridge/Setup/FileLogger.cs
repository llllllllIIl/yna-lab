namespace YnaLab.Bridge.Setup;

/// <summary>Plain text log at %USERPROFILE%\YnaLab\logs\bridge.log, trimmed to its last half when over 5 MB.</summary>
public sealed class FileLoggerProvider(string directory) : ILoggerProvider
{
    private const long MaxBytes = 5 * 1024 * 1024;
    private readonly Lock _lock = new();
    private readonly string _path = Path.Combine(directory, "bridge.log");

    public ILogger CreateLogger(string categoryName) => new FileLogger(this, categoryName);

    public void Dispose() { }

    private void Write(string line)
    {
        lock (_lock)
        {
            try
            {
                Directory.CreateDirectory(directory);
                var info = new FileInfo(_path);
                if (info.Exists && info.Length > MaxBytes)
                {
                    var text = File.ReadAllText(_path);
                    File.WriteAllText(_path, text[(text.Length / 2)..]);
                }
                File.AppendAllText(_path, line + Environment.NewLine);
            }
            catch (IOException) { }
        }
    }

    private sealed class FileLogger(FileLoggerProvider provider, string category) : ILogger
    {
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;

        public bool IsEnabled(LogLevel logLevel) =>
            logLevel >= (category.StartsWith("Microsoft", StringComparison.Ordinal) ? LogLevel.Warning : LogLevel.Information);

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
        {
            if (!IsEnabled(logLevel)) return;
            var line = $"{DateTimeOffset.Now:yyyy-MM-dd HH:mm:ss} {logLevel,-11} {category}: {formatter(state, exception)}";
            if (exception is not null) line += Environment.NewLine + exception;
            provider.Write(line);
        }
    }
}
