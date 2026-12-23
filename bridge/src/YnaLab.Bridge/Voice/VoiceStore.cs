using System.Text.Json;

namespace YnaLab.Bridge.Voice;

/// <param name="State">missing, downloading, installed or failed.</param>
/// <param name="Done">Bytes received.</param>
/// <param name="Total">Bytes of the whole download.</param>
/// <param name="Error">With failed, a sentence for the user.</param>
public sealed record VoiceInstall(string State, long Done, long Total, string? Error);

/// <summary>
/// The files of the voices on the disk: one download, only when asked, that goes on from where it had stopped.
/// They count as installed when the marker, written last, matches the catalogue.
/// </summary>
/// <param name="root">Everything about the voices lives here, outside the folder of the program: an update replaces that one.</param>
/// <param name="pack">What to download.</param>
/// <param name="freeSpace">Free bytes on the disk of a folder.</param>
internal sealed class VoiceStore(string root, VoicePack pack, HttpClient http, TimeProvider time, Func<string, long> freeSpace, ILogger<VoiceStore> log) : IDisposable
{
    /// <summary>Left free on the disk after the download.</summary>
    public const long Margin = 1_000_000_000;

    private static readonly TimeSpan BetweenReports = TimeSpan.FromMilliseconds(500);

    private readonly PackDownload _download = new(http, time);
    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly Lock _lock = new();
    private CancellationTokenSource? _stop;
    private Task _work = Task.CompletedTask;
    private long _done, _reported;
    private string? _error;

    /// <summary>State or progress changed, at most twice a second while downloading.</summary>
    public event Action<VoiceInstall>? Changed;

    public VoicePack Pack => pack;
    public string Folder => Path.Combine(root, pack.Id);
    public string SamplesFolder => Path.Combine(root, "samples");
    private string Marker => Path.Combine(Folder, "installed.json");

    public static long FreeSpace(string folder) => new DriveInfo(Path.GetPathRoot(Path.GetFullPath(folder))!).AvailableFreeSpace;

    public bool IsInstalled
    {
        get
        {
            try
            {
                return File.Exists(Marker)
                    && JsonSerializer.Deserialize<string>(File.ReadAllText(Marker)) == pack.Fingerprint
                    && pack.Files.All(f => new FileInfo(Path.Combine(Folder, f.Name)) is { Exists: true } i && i.Length == f.Size);
            }
            catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { return false; }
        }
    }

    public VoiceInstall Now
    {
        get
        {
            lock (_lock)
            {
                if (_stop is not null) return new("downloading", _done, pack.TotalSize, null);
                if (IsInstalled) return new("installed", pack.TotalSize, pack.TotalSize, null);
                return _error is null ? new("missing", 0, pack.TotalSize, null) : new("failed", _done, pack.TotalSize, _error);
            }
        }
    }

    /// <summary>Starts the download, unless it is running or already done.</summary>
    public async Task InstallAsync()
    {
        await _gate.WaitAsync();
        try
        {
            lock (_lock)
            {
                if (_stop is not null || IsInstalled) return;
                _stop = new CancellationTokenSource();
                _error = null;
                _done = pack.Files.Sum(f => PackDownload.Kept(Path.Combine(Folder, f.Name), f));
                var ct = _stop.Token;
                _work = Task.Run(() => RunAsync(ct));
            }
        }
        finally { _gate.Release(); }
        Report();
    }

    /// <summary>Deletes everything, also in the middle of the download or of a sentence.</summary>
    /// <param name="release">Called when nobody can open the files any more, to stop who has them open.</param>
    public async Task RemoveAsync(Action release)
    {
        await _gate.WaitAsync();
        try
        {
            Task work;
            lock (_lock) { _stop?.Cancel(); work = _work; }
            await work;
            if (Directory.Exists(root))
            {
                await RetryAsync(() => File.Delete(Marker));
                release();
                await RetryAsync(() => { if (Directory.Exists(root)) Directory.Delete(root, recursive: true); });
            }
            lock (_lock) (_done, _error) = (0, null);
        }
        finally { _gate.Release(); }
        Report();
    }

    public void Dispose()
    {
        lock (_lock) _stop?.Cancel();
    }

    private async Task RunAsync(CancellationToken ct)
    {
        string? error = null;
        try
        {
            await DownloadAsync(ct);
            log.LogInformation("Voices: downloaded");
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (Exception e)
        {
            log.LogWarning(e, "Voices: the download failed");
            error = Explain(e);
        }
        lock (_lock)
        {
            _stop!.Dispose();
            (_stop, _error) = (null, error);
        }
        if (!ct.IsCancellationRequested) Report();
    }

    private async Task DownloadAsync(CancellationToken ct)
    {
        Directory.CreateDirectory(Folder);
        var missing = pack.TotalSize - _done;
        if (freeSpace(Folder) < missing + Margin) throw new NoSpaceException();

        long before = 0;
        foreach (var file in pack.Files)
        {
            var start = before;
            await _download.FetchAsync(new Uri(pack.Address, file.Name), file, Path.Combine(Folder, file.Name), n => Progress(start + n), ct);
            before += file.Size;
        }
        await File.WriteAllTextAsync(Marker, JsonSerializer.Serialize(pack.Fingerprint), ct);
    }

    private void Progress(long done)
    {
        lock (_lock)
        {
            _done = done;
            if (_reported != 0 && time.GetElapsedTime(_reported) < BetweenReports) return;
            _reported = time.GetTimestamp();
        }
        Report();
    }

    private void Report() => Changed?.Invoke(Now);

    /// <summary>An antivirus or a process that is still closing can hold a file for a moment.</summary>
    private static async Task RetryAsync(Action delete)
    {
        for (var attempt = 1; ; attempt++)
        {
            try { delete(); return; }
            catch (DirectoryNotFoundException) { return; }
            catch (Exception e) when (attempt < 20 && e is IOException or UnauthorizedAccessException) { await Task.Delay(100); }
        }
    }

    private string Explain(Exception e) => e switch
    {
        NoSpaceException => $"Sul disco del PC non c'è abbastanza spazio: serve almeno {(pack.TotalSize + Margin) / 1e9:0.0} GB libero.".Replace('.', ',').Replace("libero,", "libero."),
        _ when PackDownload.IsDiskFull(e) => "Il disco del PC è pieno.",
        WrongFileException => "I file arrivati non sono quelli giusti. Riprova più tardi.",
        HttpRequestException { StatusCode: not null } => "Il sito delle voci non risponde. Riprova più tardi.",
        HttpRequestException or TimeoutException or IOException => "La connessione si è interrotta. Quando riprovi si continua da dove era arrivata.",
        _ => "Non riesco a salvare le voci sul PC.",
    };

    private sealed class NoSpaceException : Exception;
}
