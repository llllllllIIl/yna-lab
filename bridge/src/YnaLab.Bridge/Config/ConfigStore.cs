using System.Text.Json;
using System.Text.Json.Serialization;

namespace YnaLab.Bridge.Config;

public sealed record DeviceToken(string Hash, string DeviceName, DateTimeOffset CreatedAt);

public sealed class BridgeConfig
{
    public List<DeviceToken> Tokens { get; set; } = [];
    public bool AdMute { get; set; } = true;
    public string? WorkspaceDir { get; set; }
    public float[]? EqGainsDb { get; set; }
    public string? EqPreset { get; set; }
    /// <summary>smart or fast: the Claude chosen for the last call, kept ready for the next one.</summary>
    public string? CallModel { get; set; }
}

/// <summary>Reads and writes config.json; every change goes through <see cref="Update"/> under one lock.</summary>
public sealed class ConfigStore(string path)
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        WriteIndented = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    private readonly Lock _lock = new();

    public BridgeConfig Load()
    {
        lock (_lock) return LoadUnlocked();
    }

    public void Save(BridgeConfig config)
    {
        lock (_lock) SaveUnlocked(config);
    }

    public BridgeConfig Update(Action<BridgeConfig> change)
    {
        lock (_lock)
        {
            var config = LoadUnlocked();
            change(config);
            SaveUnlocked(config);
            return config;
        }
    }

    private BridgeConfig LoadUnlocked()
    {
        if (!File.Exists(path)) return new BridgeConfig();
        try
        {
            return JsonSerializer.Deserialize<BridgeConfig>(File.ReadAllText(path), Json) ?? new BridgeConfig();
        }
        catch (JsonException)
        {
            return new BridgeConfig();
        }
    }

    private void SaveUnlocked(BridgeConfig config)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var tmp = path + ".tmp";
        File.WriteAllText(tmp, JsonSerializer.Serialize(config, Json));
        File.Move(tmp, path, overwrite: true);
    }
}
