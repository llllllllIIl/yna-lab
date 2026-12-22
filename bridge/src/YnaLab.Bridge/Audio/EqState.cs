using YnaLab.Bridge.Config;

namespace YnaLab.Bridge.Audio;

/// <summary>
/// Current equalizer settings. Version changes on every Set; config.json is written one second after the last
/// change, because a finger on a slider makes sixty of them per second.
/// </summary>
public sealed class EqState : IDisposable
{
    public static readonly TimeSpan SaveDelay = TimeSpan.FromSeconds(1);

    private readonly ConfigStore _config;
    private readonly ILogger<EqState> _log;
    private readonly ITimer _saveTimer;
    private readonly Lock _saving = new();
    private volatile EqSettings _current;
    private int _version, _savedVersion;

    public EqState(ConfigStore config, TimeProvider time, ILogger<EqState> log)
    {
        _config = config;
        _log = log;
        _saveTimer = time.CreateTimer(_ => Save(), null, Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
        var c = config.Load();
        _current = EqPresets.IsValid(c.EqGainsDb) ? new EqSettings(c.EqGainsDb!, c.EqPreset ?? "custom") : EqPresets.Flat;
    }

    public EqSettings Current => _current;
    public int Version => Volatile.Read(ref _version);

    public void Set(EqSettings settings)
    {
        if (!EqPresets.IsValid(settings.GainsDb)) throw new ArgumentException("10 bande tra -12 e +12 dB", nameof(settings));
        _current = settings with { GainsDb = (float[])settings.GainsDb.Clone() };
        Interlocked.Increment(ref _version);
        _saveTimer.Change(SaveDelay, Timeout.InfiniteTimeSpan);
    }

    private void Save()
    {
        lock (_saving)
        {
            var version = Version;
            if (version == _savedVersion) return;
            var settings = _current;
            try
            {
                _config.Update(c => { c.EqGainsDb = settings.GainsDb; c.EqPreset = settings.Preset; });
                _savedVersion = version;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                _log.LogWarning(ex, "Equalizer not saved; the next change tries again");
            }
        }
    }

    public void Dispose()
    {
        _saveTimer.Dispose();
        Save();
    }
}
