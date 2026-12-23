using System.Text.RegularExpressions;

namespace YnaLab.Bridge.Call;

/// <summary>How dangerous it is to open a program, a document or a page.</summary>
internal static partial class Opening
{
    private static readonly HashSet<string> Programs = new(StringComparer.OrdinalIgnoreCase)
    {
        "explorer", "notepad", "calc", "mspaint", "chrome", "msedge", "firefox", "brave", "opera", "code", "blender", "vlc", "spotify",
    };

    private static readonly HashSet<string> Schemes = new(StringComparer.OrdinalIgnoreCase) { "http", "https", "mailto", "ms-settings", "shell", "spotify" };

    private static readonly HashSet<string> Scripts = new(StringComparer.OrdinalIgnoreCase)
    {
        ".ps1", ".psm1", ".bat", ".cmd", ".com", ".vbs", ".vbe", ".js", ".jse", ".wsf", ".wsh", ".hta", ".scr", ".reg", ".lnk", ".url", ".pif", ".py", ".jar", ".cpl", ".inf", ".dll",
        ".chm", ".msc", ".sct", ".application", ".appref-ms", ".settingcontent-ms", ".docm", ".xlsm", ".pptm", ".xll", ".iso", ".img", ".vhd", ".vhdx",
    };

    private static readonly HashSet<string> Installers = new(StringComparer.OrdinalIgnoreCase) { ".msi", ".msix", ".msixbundle", ".appx", ".appxbundle", ".msp" };

    public static bool IsKnownProgram(string name) => Programs.Contains(name);

    /// <summary>A file that does something when it is opened.</summary>
    public static bool IsRunnable(string file)
    {
        var extension = Path.GetExtension(file.TrimEnd('.', ' '));
        return extension.Equals(".exe", StringComparison.OrdinalIgnoreCase) || Scripts.Contains(extension) || Installers.Contains(extension);
    }

    public static RiskVerdict WithStartProcess(IReadOnlyList<PsWord> arguments)
    {
        // Every option but these can change who runs the program, or hide it.
        var known = new[] { "filepath", "argumentlist", "args", "wait", "passthru", "windowstyle", "workingdirectory" };
        if (arguments.Where(w => w.IsParameter).Any(w => !known.Any(k => CommandRisk.HasParameter([w], k)))) return RiskVerdict.High(RiskReason.RunOther);

        var values = new List<PsWord>();
        PsWord? target = null;
        for (var i = 0; i < arguments.Count; i++)
        {
            if (!arguments[i].IsParameter) { values.Add(arguments[i]); continue; }
            if (CommandRisk.HasParameter([arguments[i]], "filepath") && i + 1 < arguments.Count) target = arguments[++i];
            else if (CommandRisk.HasParameter([arguments[i]], "windowstyle") || CommandRisk.HasParameter([arguments[i]], "workingdirectory")) i++;
        }
        if (target is null && values.Count > 0)
        {
            target = values[0];
            values.RemoveAt(0);
        }
        return target is null ? RiskVerdict.High(RiskReason.Unclear) : Of(target, values);
    }

    /// <param name="target">What to open.</param>
    /// <param name="arguments">What is passed to it.</param>
    /// <param name="typed">Written directly as a command: PowerShell then also finds "name.ps1" for "name".</param>
    public static RiskVerdict Of(PsWord target, IReadOnlyList<PsWord> arguments, bool typed = false)
    {
        if (target.Expands || target.Broken || target.IsBlock) return RiskVerdict.High(RiskReason.RunOther);
        var text = target.Text.Trim();
        if (text.StartsWith(@"\\", StringComparison.Ordinal) || text.AsSpan().ContainsAny('*', '?') && !text.Contains("://")
            || !target.Quoted && text.Contains(',')) return RiskVerdict.High(RiskReason.Unclear); // another PC, or more than one thing
        if (Scheme().Match(text) is { Success: true } scheme)
            return Schemes.Contains(scheme.Groups[1].Value) && arguments.Count == 0 ? RiskVerdict.Normal : RiskVerdict.High(RiskReason.Unclear);

        var file = text.Split('\\', '/')[^1].TrimEnd('.', ' ');
        var extension = Path.GetExtension(file);
        if (Installers.Contains(extension) || Installer().IsMatch(file)) return RiskVerdict.High(RiskReason.Install);
        if (Scripts.Contains(extension)) return RiskVerdict.High(RiskReason.RunOther);

        var name = KnownCommands.NameOf(file);
        var hasFolder = file.Length < text.Length;
        if (hasFolder && (extension.Equals(".exe", StringComparison.OrdinalIgnoreCase) && !IsInstalled(text) || typed && extension.Length == 0))
            return RiskVerdict.High(RiskReason.RunOther);
        if (KnownCommands.ReasonOf(name, arguments) is var reason and not RiskReason.Unclear) return RiskVerdict.High(reason);
        if (arguments.Count > 0 && !Programs.Contains(name)) return RiskVerdict.High(RiskReason.Unclear);
        // blender --python, chrome --load-extension; and explorer runs what it is given.
        if (arguments.Any(w => Option().IsMatch(w.Text) || name == "explorer" && IsRunnable(w.Text))) return RiskVerdict.High(RiskReason.RunOther);
        return RiskVerdict.Normal;
    }

    private static bool IsInstalled(string path) =>
        !path.Contains("..", StringComparison.Ordinal) && InstalledPrograms().IsMatch(path.Replace('/', '\\'));

    [GeneratedRegex(@"^[A-Za-z]:\\(Program Files( \(x86\))?|Users\\[^\\]+\\AppData\\Local\\Programs)\\", RegexOptions.IgnoreCase)]
    private static partial Regex InstalledPrograms();

    [GeneratedRegex(@"^([A-Za-z][A-Za-z0-9+.-]+):")]
    private static partial Regex Scheme();

    [GeneratedRegex(@"(^|\s)--?[A-Za-z]")]
    private static partial Regex Option();

    [GeneratedRegex(@"setup|install|unins|update", RegexOptions.IgnoreCase)]
    private static partial Regex Installer();
}
