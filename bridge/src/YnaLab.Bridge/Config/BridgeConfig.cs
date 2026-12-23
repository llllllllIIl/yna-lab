namespace YnaLab.Bridge.Config;

public sealed record DeviceToken(string Hash, string DeviceName, DateTimeOffset CreatedAt);

/// <summary>What config.json holds. New properties need a default, so that older files keep loading.</summary>
public sealed class BridgeConfig
{
    /// <summary>Tells this PC from another one with the same address. Created once, never changed.</summary>
    public string? BridgeId { get; set; }

    public List<DeviceToken> Tokens { get; set; } = [];
    public bool AdMute { get; set; } = true;

    /// <summary>The app muted for an ad and not heard again yet. Windows would keep it silent for ever, even if this program is killed.</summary>
    public string? MutedApp { get; set; }

    public string? WorkspaceDir { get; set; }
    public float[]? EqGainsDb { get; set; }
    public string? EqPreset { get; set; }

    /// <summary>What the phone wants to be told about the chats. Null: never chosen.</summary>
    public NotificationSettings? Notifications { get; set; }

    /// <summary>The model of the last call, "smart" or "fast".</summary>
    public string? CallModel { get; set; }
}
