namespace YnaLab.Bridge.Call;

/// <summary>Places where a changed file can break Windows, a program or Claude itself, or runs by itself.</summary>
internal static class SensitivePaths
{
    private static readonly string[] Parts =
    [
        @"\windows", @"\program files", @"\programdata", @"\system32", @"start menu\programs\startup", @"\.claude", @"\.ssh", @"\.git\", @"\ynalab\",
        "hklm:", "hkcu:", "hkcr:", "hku:", "registry::", "$env:windir", "$env:systemroot", "$env:programfiles", "${env:programfiles", "$env:programdata",
        "shell:startup", "$profile", "profile.ps1", @"\drivers\etc",
    ];

    public static bool Contains(string path)
    {
        var p = path.Replace('/', '\\').ToLowerInvariant();
        return Parts.Any(part => p.Contains(part, StringComparison.Ordinal));
    }
}
