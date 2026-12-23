namespace YnaLab.Bridge.Config;

/// <summary>Which chats may call for attention, and for what (docs/api.md, "Notifications").</summary>
public sealed record NotificationSettings
{
    public bool Images { get; init; } = true;
    public bool Question { get; init; } = true;
    public bool Approval { get; init; } = true;
    public bool Done { get; init; }
    public bool Failed { get; init; } = true;
    public IReadOnlyList<string> Muted { get; init; } = [];
}
