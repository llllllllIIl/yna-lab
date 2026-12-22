using System.Text;

namespace YnaLab.Bridge.Diagnostics;

/// <summary>
/// Plain text log: bridge.log, then bridge.1.log and bridge.2.log, a few MB in all. A warning or an error repeated
/// within ten minutes is written once and then counted. Tokens are taken out of every line.
/// </summary>
public sealed class FileLoggerProvider(string directory, TimeProvider time, long maxBytes = FileLoggerProvider.DefaultMaxBytes) : ILoggerProvider
{
    public const long DefaultMaxBytes = 2 * 1024 * 1024;
    public static readonly TimeSpan RepeatWindow = TimeSpan.FromMinutes(10);
    private const int OldFiles = 2;

    private sealed class Repeated(string summary, DateTimeOffset since)
    {
        public string Summary => summary;
        public DateTimeOffset Since => since;
        public int Count { get; set; }
    }

    private readonly Lock _lock = new();
    private readonly string _path = Path.Combine(directory, "bridge.log");
    private readonly Dictionary<string, Repeated> _repeated = [];

    public ILogger CreateLogger(string categoryName) => new FileLogger(this, categoryName);

    public void Dispose()
    {
        lock (_lock) EndRepetitions(DateTimeOffset.MaxValue);
    }

    private void Add(LogLevel level, string category, string message, Exception? exception)
    {
        var summary = LogSecrets.Hide($"{category}: {message}");
        var text = exception is null ? summary : summary + Environment.NewLine + LogSecrets.Hide(exception.ToString());
        lock (_lock)
        {
            var now = time.GetUtcNow();
            EndRepetitions(now);
            if (level >= LogLevel.Warning)
            {
                if (_repeated.TryGetValue(text, out var same))
                {
                    same.Count++;
                    return;
                }
                _repeated[text] = new Repeated(summary, now);
            }
            Write(level, text);
        }
    }

    private void EndRepetitions(DateTimeOffset now)
    {
        foreach (var (text, repeated) in _repeated.Where(r => now - r.Value.Since >= RepeatWindow).ToList())
        {
            _repeated.Remove(text);
            if (repeated.Count > 0) Write(LogLevel.Warning, $"Repeated {repeated.Count} more times: {repeated.Summary}");
        }
    }

    private void Write(LogLevel level, string text)
    {
        var line = Encoding.UTF8.GetBytes($"{time.GetLocalNow():yyyy-MM-dd HH:mm:ss} {level,-11} {text}{Environment.NewLine}");
        try
        {
            Directory.CreateDirectory(directory);
            if (File.Exists(_path) && new FileInfo(_path).Length + line.Length > maxBytes) TurnOver();
            File.AppendAllBytes(_path, line);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // Somebody is reading the file: a lost line is better than a program that stops.
        }
    }

    private void TurnOver()
    {
        for (var n = OldFiles; n > 0; n--)
        {
            var newer = n == 1 ? _path : Old(n - 1);
            if (File.Exists(newer)) File.Move(newer, Old(n), overwrite: true);
        }
    }

    private string Old(int number) => Path.Combine(directory, $"bridge.{number}.log");

    private sealed class FileLogger(FileLoggerProvider provider, string category) : ILogger
    {
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;

        public bool IsEnabled(LogLevel logLevel) =>
            logLevel >= (category.StartsWith("Microsoft", StringComparison.Ordinal) ? LogLevel.Warning : LogLevel.Information);

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
        {
            if (IsEnabled(logLevel)) provider.Add(logLevel, category, formatter(state, exception), exception);
        }
    }
}
