using System.Text.RegularExpressions;

namespace YnaLab.Bridge.Call;

/// <summary>The question for a PowerShell command.</summary>
internal static partial class CommandQuestion
{
    public static string Of(string? description, RiskVerdict verdict)
    {
        var said = description?.Trim() ?? "";
        var serious = verdict.Reasons.Where(r => r != RiskReason.Unclear).ToList();
        if (!ItalianQuestion.IsUsable(said))
        {
            var what = serious.Count == 0 ? "sul PC" : "che " + SpokenTime.And(serious.Select(Effect).ToList());
            return $"Posso eseguire un comando {what}? Lo vedi sullo schermo.";
        }
        var hidden = serious.Where(r => !Words(r).IsMatch(said)).Select(Effect).ToList();
        if (hidden.Count > 0) return $"Attenzione, il comando {SpokenTime.And(hidden)}. {said}";
        return serious.Count == 0 && verdict.Risk == Risk.High ? $"Guarda bene il comando sullo schermo, non lo riconosco. {said}" : said;
    }

    private static string Effect(RiskReason reason) => reason switch
    {
        RiskReason.Delete => "cancella qualcosa",
        RiskReason.ShutDown => "spegne o riavvia il PC",
        RiskReason.ClosePrograms => "chiude dei programmi",
        RiskReason.Send => "manda dei dati su internet",
        RiskReason.Install => "installa o toglie dei programmi",
        RiskReason.WindowsSettings => "cambia le impostazioni di Windows",
        RiskReason.RunOther => "avvia altri comandi",
        _ => "può sovrascrivere dei file",
    };

    /// <summary>Words with which Claude's question already says it.</summary>
    private static Regex Words(RiskReason reason) => reason switch
    {
        RiskReason.Delete => Deleting(),
        RiskReason.ShutDown => ShuttingDown(),
        RiskReason.ClosePrograms => Closing(),
        RiskReason.Send => Sending(),
        RiskReason.Install => Installing(),
        RiskReason.WindowsSettings => Settings(),
        RiskReason.RunOther => Running(),
        _ => Overwriting(),
    };

    private const RegexOptions Loose = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;

    [GeneratedRegex(@"\b(cancell|elimin|rimuov|svuot|butt|formatt)", Loose)] private static partial Regex Deleting();
    [GeneratedRegex(@"\b(speng|spegn|riavvi)", Loose)] private static partial Regex ShuttingDown();
    [GeneratedRegex(@"\b(chiud|termin|ferm)", Loose)] private static partial Regex Closing();
    [GeneratedRegex(@"\b(mand|invi|pubblic|spedi|caric)", Loose)] private static partial Regex Sending();
    [GeneratedRegex(@"\b(install|disinstall|aggiorn)", Loose)] private static partial Regex Installing();
    [GeneratedRegex(@"\b(impostazion|registro|servizi|imposto)", Loose)] private static partial Regex Settings();
    [GeneratedRegex(@"\b(esegu|avvi|lanci)", Loose)] private static partial Regex Running();
    [GeneratedRegex(@"\b(sovrascriv|sostitu|riscriv|copi|salv|scriv)", Loose)] private static partial Regex Overwriting();
}
