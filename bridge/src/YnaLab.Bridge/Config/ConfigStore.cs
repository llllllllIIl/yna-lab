using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.Extensions.Logging.Abstractions;

namespace YnaLab.Bridge.Config;

/// <summary>
/// The settings, read from config.json once and then kept in memory. A save goes to a new file that is flushed
/// to disk and swapped in; the version before it stays as config.json.bak. A damaged file is replaced by that
/// copy and set aside, and a file that could not be read is never written over.
/// </summary>
public sealed class ConfigStore(string path, TimeProvider? time = null, ILogger<ConfigStore>? log = null) : IDisposable
{
    /// <summary>How long <see cref="UpdateSoon"/> collects changes, and the pause before a failed save is tried again.</summary>
    public static readonly TimeSpan SaveDelay = TimeSpan.FromSeconds(1);

    private const int OpenAttempts = 5;
    private static readonly TimeSpan OpenPause = TimeSpan.FromMilliseconds(200);

    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        WriteIndented = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    private readonly string _backup = path + ".bak";
    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly ILogger _log = log ?? NullLogger<ConfigStore>.Instance;
    private readonly Lock _lock = new();
    private byte[]? _content; // null until the file could be read
    private bool _unsaved;
    private bool _saveFailed;
    private ITimer? _saveTimer;

    public string BridgeId => Load().BridgeId!;

    /// <summary>A copy of the settings: changing it changes nothing.</summary>
    /// <exception cref="ConfigUnavailableException">The file could not be read yet; the next call tries again.</exception>
    public BridgeConfig Load()
    {
        lock (_lock) return Parse(Content())!;
    }

    /// <summary>Changes the settings and saves them before returning.</summary>
    public BridgeConfig Update(Action<BridgeConfig> change)
    {
        lock (_lock)
        {
            var before = Parse(Content())!;
            var after = Apply(change);
            if (_unsaved) Save();
            // A second save puts a new pairing in the .bak as well: from now on, losing one file loses nothing.
            if (!_unsaved && !after.Tokens.SequenceEqual(before.Tokens)) Save();
            return after;
        }
    }

    /// <summary>For values that change many times a second: visible at once, saved together a moment later.</summary>
    public void UpdateSoon(Action<BridgeConfig> change)
    {
        lock (_lock)
        {
            Apply(change);
            if (_unsaved) SaveLater();
        }
    }

    /// <summary>Reads the file at start, waiting up to a second if another program is using it.</summary>
    public async Task OpenAsync()
    {
        for (var attempt = 1; ; attempt++)
        {
            try
            {
                Load();
                return;
            }
            catch (ConfigUnavailableException ex)
            {
                if (attempt == OpenAttempts)
                {
                    _log.LogError(ex, "config.json cannot be read; every request will try again");
                    return;
                }
                await Task.Delay(OpenPause, _time);
            }
        }
    }

    public void Dispose() => SaveNow();

    private BridgeConfig Apply(Action<BridgeConfig> change)
    {
        var before = Content();
        var config = Parse(before)!;
        change(config);
        _content = Serialize(config);
        _unsaved |= !_content.AsSpan().SequenceEqual(before);
        return config;
    }

    private byte[] Content()
    {
        if (_content is not null) return _content;
        try
        {
            var config = Read(out var repaired);
            if (config.BridgeId is null)
            {
                config.BridgeId = Guid.NewGuid().ToString();
                repaired = true;
            }
            _content = Serialize(config);
            if (repaired) Save();
            return _content;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            throw new ConfigUnavailableException(ex);
        }
    }

    private BridgeConfig Read(out bool repaired)
    {
        var main = ReadFile(path);
        repaired = false;
        if (Parse(main) is { } good) return good;

        // The copy is read before anything is moved: if it is in use, everything stays as it is for the next try.
        var backup = ReadFile(_backup);
        var saved = Parse(backup);
        if (main is not null) SetAside(path);
        if (backup is not null && saved is null) SetAside(_backup);
        if (saved is not null) _log.LogWarning("Settings restored from {File}", Path.GetFileName(_backup));
        repaired = true;
        return saved ?? new BridgeConfig();
    }

    private static byte[]? ReadFile(string file)
    {
        try
        {
            using var stream = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var bytes = new byte[stream.Length];
            stream.ReadExactly(bytes);
            return bytes;
        }
        catch (Exception ex) when (ex is FileNotFoundException or DirectoryNotFoundException)
        {
            return null;
        }
    }

    /// <summary>Null when the content is missing or damaged.</summary>
    private static BridgeConfig? Parse(byte[]? content)
    {
        if (content is null) return null;
        try
        {
            var text = content.AsSpan();
            if (text.StartsWith("\uFEFF"u8)) text = text[3..]; // an editor may have added it
            return JsonSerializer.Deserialize<BridgeConfig>(text, Json);
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static byte[] Serialize(BridgeConfig config) => JsonSerializer.SerializeToUtf8Bytes(config, Json);

    private void SetAside(string file)
    {
        var name = $"config.corrupt-{_time.GetLocalNow():yyyy-MM-dd-HHmmss}";
        var target = Path.Combine(Path.GetDirectoryName(path)!, name + ".json");
        for (var n = 2; File.Exists(target); n++) target = Path.Combine(Path.GetDirectoryName(path)!, $"{name}-{n}.json");
        File.Move(file, target);
        _log.LogError("{File} was damaged; it is kept as {Target}", Path.GetFileName(file), Path.GetFileName(target));
    }

    private void Save()
    {
        try
        {
            Write(_content!);
            if (_saveFailed) _log.LogInformation("Settings saved again");
            _unsaved = _saveFailed = false;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            if (!_saveFailed) _log.LogWarning(ex, "Settings not saved; trying again every second");
            _unsaved = _saveFailed = true;
            SaveLater();
        }
    }

    private void Write(byte[] content)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var next = path + ".tmp";
        using (var stream = new FileStream(next, FileMode.Create, FileAccess.Write, FileShare.None))
        {
            stream.Write(content);
            stream.Flush(flushToDisk: true);
        }
        if (File.Exists(path)) File.Replace(next, path, _backup, ignoreMetadataErrors: true);
        else File.Move(next, path);
    }

    private void SaveLater() =>
        _saveTimer ??= _time.CreateTimer(_ => SaveNow(), null, SaveDelay, Timeout.InfiniteTimeSpan);

    private void SaveNow()
    {
        lock (_lock)
        {
            _saveTimer?.Dispose();
            _saveTimer = null;
            if (_unsaved) Save();
        }
    }
}
