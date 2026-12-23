using System.Text.RegularExpressions;

namespace YnaLab.Bridge.Call;

/// <summary>Low: only looks. Normal: a small change. High: cannot be undone, or the bridge is not sure; needs the button.</summary>
public enum Risk { Low, Normal, High }

/// <summary>Why something is high, the most serious first.</summary>
public enum RiskReason { Delete, ShutDown, ClosePrograms, Send, Install, WindowsSettings, RunOther, Overwrite, Unclear, None }

public readonly record struct RiskVerdict
{
    private readonly int _reasons;

    private RiskVerdict(Risk risk, int reasons)
    {
        Risk = risk;
        _reasons = reasons;
    }

    public static readonly RiskVerdict Low = new(Risk.Low, 0);
    public static readonly RiskVerdict Normal = new(Risk.Normal, 0);
    public static RiskVerdict High(RiskReason reason) => new(Risk.High, 1 << (int)reason);

    public Risk Risk { get; }

    /// <summary>The most serious reason.</summary>
    public RiskReason Reason => Reasons.FirstOrDefault(RiskReason.None);

    /// <summary>Everything that makes it high, the most serious first.</summary>
    public IEnumerable<RiskReason> Reasons
    {
        get
        {
            var reasons = _reasons;
            return Enum.GetValues<RiskReason>().Where(r => (reasons & 1 << (int)r) != 0);
        }
    }

    public RiskVerdict Worst(RiskVerdict other) => new((Risk)Math.Max((int)Risk, (int)other.Risk), _reasons | other._reasons);
}

/// <summary>
/// How dangerous a PowerShell command is, decided without trusting what Claude says about it.
/// Works by exclusion: every command in the text must be known to be harmless, everything else is high.
/// </summary>
public static partial class CommandRisk
{
    public static RiskVerdict Of(string command)
    {
        if (string.IsNullOrWhiteSpace(command)) return RiskVerdict.High(RiskReason.Unclear);
        if (PowerShellScanner.Scan(command) is not { } statements)
            return RiskVerdict.High(RiskReason.Unclear).Worst(ReasonsInText(command));
        var verdict = statements.Aggregate(RiskVerdict.Low, (worst, s) => worst.Worst(OfStatement(s)));
        // The place can be written far from the change: Set-Location C:\Windows; New-Item a.txt
        return statements.Any(ChangesFiles) && (SensitivePaths.Contains(command) || command.Contains("startup", StringComparison.OrdinalIgnoreCase))
            ? verdict.Worst(RiskVerdict.High(RiskReason.WindowsSettings))
            : verdict;
    }

    private static bool ChangesFiles(PsStatement s) =>
        s.Redirects.Any(r => r.Append)
        || s.Words.Any(w => (s.Called || !w.Quoted) && KnownCommands.FileChanges.Contains(KnownCommands.NameOf(w.Text)))
        || HasParameter(s.Words, "outfile");

    /// <summary>For a text that cannot be split into commands: at least say the worst that it names.</summary>
    private static RiskVerdict ReasonsInText(string command) =>
        Names().Matches(command).Aggregate(RiskVerdict.High(RiskReason.Unclear),
            (worst, m) => worst.Worst(RiskVerdict.High(KnownCommands.ReasonOf(m.Value, []))));

    private static RiskVerdict OfStatement(PsStatement s)
    {
        var verdict = RiskVerdict.Low;
        foreach (var method in s.Methods.Where(m => !KnownCommands.HarmlessMembers.Contains(m)))
            verdict = verdict.Worst(RiskVerdict.High(KnownCommands.ReasonOfMethod(method)));
        foreach (var redirect in s.Redirects.Where(r => r.Target.ToLowerInvariant() is not ("$null" or "nul")))
            verdict = verdict.Worst(!redirect.Append || SensitivePaths.Contains(redirect.Target) ? RiskVerdict.High(RiskReason.Overwrite)
                : Opening.IsRunnable(redirect.Target) ? RiskVerdict.High(RiskReason.RunOther) : RiskVerdict.Normal);
        if (s.Words.Any(w => w.Text == "--%")) verdict = verdict.Worst(RiskVerdict.High(RiskReason.Unclear));
        return verdict.Worst(OfWords(s.Words, s.Called, s.InTable));
    }

    private static RiskVerdict OfWords(IReadOnlyList<PsWord> words, bool called, bool inTable)
    {
        if (words.Count == 0) return called ? RiskVerdict.High(RiskReason.RunOther) : RiskVerdict.Low;
        var first = words[0];
        if (called) return first.Expands || first.IsBlock ? RiskVerdict.High(RiskReason.RunOther) : OfCommand(first, words);

        // $x = Get-Process, @{ Nome = 'x' }: what counts is on the right.
        var equals = words.TakeWhile(w => w.Quoted || w.Text != "=").Count();
        if (equals < words.Count && (inTable || first.Text[0] is '$' or '['))
        {
            var target = inTable || Variable().IsMatch(first.Text) || first.Text.Equals("[Console]::OutputEncoding", StringComparison.OrdinalIgnoreCase)
                ? RiskVerdict.Low
                : RiskVerdict.High(RiskReason.Unclear); // changes something of an object: a priority, a list of rules
            return target.Worst(OfWords(words.Skip(equals + 1).ToList(), false, false));
        }
        if (first.IsBlock || first.Quoted || first.Text.Length == 0) return RiskVerdict.Low;
        if (first.Text[0] is '$' or '[' or '@' or '-' or '!' or ',' or '+' || first.Text.StartsWith(".", StringComparison.Ordinal) && MemberOnly().IsMatch(first.Text))
        {
            // foreach ($f in Get-ChildItem)
            return words.Count > 2 && words[1].Text.Equals("in", StringComparison.OrdinalIgnoreCase)
                ? OfWords(words.Skip(2).ToList(), false, false)
                : RiskVerdict.Low;
        }
        if (Number().IsMatch(first.Text) || first.Text is "*" or "/" or "=") return RiskVerdict.Low;
        if (KnownCommands.Keywords.Contains(first.Text) && !first.Broken) return OfWords(words.Skip(1).ToList(), false, false);
        return OfCommand(first, words);
    }

    private static RiskVerdict OfCommand(PsWord first, IReadOnlyList<PsWord> words)
    {
        var arguments = words.Skip(1).ToList();
        var name = KnownCommands.NameOf(first.Text);
        if (first.Text == ".") return RiskVerdict.High(RiskReason.RunOther);
        if (first.Broken || first.Expands) return RiskVerdict.High(KnownCommands.ReasonOf(name, arguments));
        if (first.Text.Contains('\\') && name.Contains('\\') || first.Text.Contains('/')) return Opening.Of(first, arguments, typed: true);

        if (first.Text.EndsWith("sort.exe", StringComparison.OrdinalIgnoreCase)) return RiskVerdict.High(RiskReason.Overwrite); // not Sort-Object: it can write
        if (KnownCommands.AsksTheNetwork(name) && arguments.Any(w => w.Expands)) return RiskVerdict.High(RiskReason.Send); // a name to look up can carry a file
        if (KnownCommands.Looks(name, arguments)) return RiskVerdict.Low;
        if (arguments.Any(w => !w.Quoted && Splat().IsMatch(w.Text))) return RiskVerdict.High(RiskReason.Unclear);
        return name switch
        {
            "foreach-object" or "%" => arguments.Where(w => !w.IsParameter && !w.IsBlock).Select(w => w.Text)
                .Where(m => !KnownCommands.HarmlessMembers.Contains(m))
                .Aggregate(RiskVerdict.Low, (worst, m) => worst.Worst(RiskVerdict.High(KnownCommands.ReasonOfMethod(m)))),
            "new-item" or "ni" => Creating(arguments),
            "mkdir" or "md" or "add-content" or "ac" => Touching(arguments, forced: false),
            "rename-item" or "rni" or "ren" or "move-item" or "mi" or "mv" or "move" or "expand-archive" or "compress-archive" =>
                Touching(arguments, HasParameter(arguments, "force") || HasParameter(arguments, "update")),
            "set-clipboard" or "scb" => RiskVerdict.Normal,
            "invoke-webrequest" or "iwr" or "invoke-restmethod" or "irm" or "wget" => Downloading(arguments),
            "start-process" or "start" or "saps" => Opening.WithStartProcess(arguments),
            "invoke-item" or "ii" => arguments.Where(w => !w.IsParameter).ToList() is [var item] ? Opening.Of(item, []) : RiskVerdict.High(RiskReason.Unclear),
            _ when Opening.IsKnownProgram(name) => Opening.Of(first, arguments),
            _ => RiskVerdict.High(KnownCommands.ReasonOf(name, arguments)),
        };
    }

    private static RiskVerdict Creating(IReadOnlyList<PsWord> arguments)
    {
        var type = (ValueOf(arguments, "itemtype") ?? ValueOf(arguments, "type"))?.ToLowerInvariant();
        if (type is not (null or "file" or "directory")) return RiskVerdict.High(RiskReason.Unclear); // links can point anywhere
        return Touching(arguments, forced: type != "directory" && HasParameter(arguments, "force"));
    }

    private static RiskVerdict Touching(IReadOnlyList<PsWord> arguments, bool forced)
    {
        if (arguments.Any(w => SensitivePaths.Contains(w.Text))) return RiskVerdict.High(RiskReason.WindowsSettings);
        if (arguments.Any(w => Opening.IsRunnable(w.Text))) return RiskVerdict.High(RiskReason.RunOther);
        return forced ? RiskVerdict.High(RiskReason.Overwrite) : RiskVerdict.Normal;
    }

    private static RiskVerdict Downloading(IReadOnlyList<PsWord> arguments)
    {
        if (arguments.Where(w => w.IsParameter).Any(w => w.Text.ToLowerInvariant().TrimEnd(':') is not ("-uri" or "-outfile" or "-usebasicparsing" or "-timeoutsec")))
            return RiskVerdict.High(RiskReason.Send);
        var file = ValueOf(arguments, "outfile");
        if (file is not null && (Opening.IsRunnable(file) || SensitivePaths.Contains(file))) return RiskVerdict.High(RiskReason.RunOther);
        return RiskVerdict.Normal;
    }

    /// <summary>PowerShell accepts any beginning of a parameter's name: -Force, -Fo, -F, -Force:$true.</summary>
    internal static bool HasParameter(IReadOnlyList<PsWord> words, string name) => words.Any(w => IsParameter(w, name));

    internal static string? ValueOf(IReadOnlyList<PsWord> words, string name)
    {
        for (var i = 0; i < words.Count; i++)
        {
            if (!IsParameter(words[i], name)) continue;
            var colon = words[i].Text.IndexOf(':');
            if (colon > 0 && colon < words[i].Text.Length - 1) return words[i].Text[(colon + 1)..];
            return i + 1 < words.Count ? words[i + 1].Text : "";
        }
        return null;
    }

    private static bool IsParameter(PsWord word, string name) =>
        word.IsParameter && name.StartsWith(word.Text[1..].Split(':')[0], StringComparison.OrdinalIgnoreCase);

    [GeneratedRegex(@"^(\[[\w.\[\]]+\])?\$(global:|script:|local:)?\w+(\+|-)?$", RegexOptions.IgnoreCase)]
    private static partial Regex Variable();

    [GeneratedRegex(@"^\.\w+(\.\w+)*$")]
    private static partial Regex MemberOnly();

    [GeneratedRegex(@"^(0x[0-9a-f]+|\d+(\.\d+)?([kmgtp]b)?(\.\.\d+)?)$", RegexOptions.IgnoreCase)]
    private static partial Regex Number();

    [GeneratedRegex(@"^@[A-Za-z_]")]
    private static partial Regex Splat();

    [GeneratedRegex(@"[\w-]+(\.exe)?", RegexOptions.IgnoreCase)]
    private static partial Regex Names();
}
