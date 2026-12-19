using Microsoft.Win32;

namespace YnaLab.Bridge.Setup;

/// <summary>
/// Starts the bridge when the user signs in to Windows, through the per-user Run key: no admin rights
/// needed (a logon scheduled task is refused without them), and it runs inside the user's session,
/// where media keys, Spotify, audio capture and the Claude login exist.
/// </summary>
public static class StartupInstaller
{
    public const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
    public const string ValueName = "YnaLabBridge";

    public static string RunValue(string exePath) => $"\"{exePath}\"";

    public static int Install(string exePath)
    {
        using var key = Registry.CurrentUser.CreateSubKey(RunKeyPath, writable: true);
        key.SetValue(ValueName, RunValue(exePath));
        return 0;
    }

    public static int Uninstall()
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: true);
        key?.DeleteValue(ValueName, throwOnMissingValue: false);
        return 0;
    }
}
