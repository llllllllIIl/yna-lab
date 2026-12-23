namespace YnaLab.Bridge.Call;

/// <summary>Which tools the Claude of a call has, and which ones it uses without asking.</summary>
internal static class CallTools
{
    public const string Server = "ynalab";

    /// <summary>Those of Claude Code; the others stay out, to start quickly and to do nothing unexpected.</summary>
    public const string OfClaude = "Read,Glob,Grep,WebSearch,WebFetch,PowerShell,Edit,Write";

    private static readonly string[] FreeOfClaude = ["Read", "Glob", "Grep", "WebSearch"];

    /// <summary>They only look, or change what the phone shows.</summary>
    private static readonly string[] FreeOfBridge =
    [
        "chats_list", "chat_read", "chats_search", "chat_images", "chat_show_on_phone", "pc_windows",
        "screenshot", "phone_screenshot", "agenda_list", "alarms_list", "app_open",
    ];

    public static string Free => string.Join(',', [.. FreeOfClaude, .. FreeOfBridge.Select(t => ApprovalWriter.ToolPrefix + t)]);

    /// <summary>Also of what is free: keys, passwords, the data of browsers and the files of Claude itself are never read.</summary>
    public static readonly string[] Forbidden =
    [
        "Read(~/.claude/**)", "Read(~/.claude.json)", "Read(~/.ssh/**)", "Read(~/.aws/**)", "Read(~/YnaLab/**)",
        "Read(//**/.env*)", "Read(//**/*.key)", "Read(//**/*.pem)", "Read(//**/*.pfx)", "Read(//**/*.kdbx)",
        "Read(~/AppData/Local/Google/Chrome/User Data/**)", "Read(~/AppData/Local/Microsoft/Edge/User Data/**)", "Read(~/AppData/Roaming/Mozilla/**)",
    ];
}
