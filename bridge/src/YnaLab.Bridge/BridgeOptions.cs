namespace YnaLab.Bridge;

/// <summary>Where the bridge listens and keeps its files.</summary>
public sealed class BridgeOptions
{
    private static readonly string Home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);

    public int Port { get; init; } = 8765;

    /// <summary>%USERPROFILE%\YnaLab — never %APPDATA%, which is virtualized for packaged apps.</summary>
    public string DataDir { get; init; } = Path.Combine(Home, "YnaLab");

    public string WorkspaceDir { get; init; } = Path.Combine(Home, "AssistenteiPhone");

    public string ClaudeProjectsDir { get; init; } = Path.Combine(Home, ".claude", "projects");

    /// <summary>One small file per running Claude, written by Claude Code: which chats are open and what they are doing.</summary>
    public string ClaudeSessionsDir { get; init; } = Path.Combine(Home, ".claude", "sessions");

    public string FfmpegPath { get; init; } = "ffmpeg";

    public string ClaudePath { get; init; } = "claude";

    public bool AdMute { get; init; } = true;

    public string ConfigPath => Path.Combine(DataDir, "config.json");

    public string LogDir => Path.Combine(DataDir, "logs");
}
