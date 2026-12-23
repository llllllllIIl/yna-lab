using System.Text.RegularExpressions;

namespace YnaLab.Bridge.Call;

/// <summary>Claude is asked to describe a command as a short question in Italian. Tells if it did, so that it can be read aloud.</summary>
public static partial class ItalianQuestion
{
    private const int Shortest = 8, Longest = 160;

    public static bool IsUsable(string? text)
    {
        var t = text?.Trim() ?? "";
        if (t.Length is < Shortest or > Longest || t[^1] != '?' || t.Contains('\n')) return false;
        if (NotForTheEar().IsMatch(t)) return false;
        var words = Word().Matches(t.ToLowerInvariant()).Select(m => m.Value).ToList();
        return words.Count > 1 && !words.Any(English.Contains) && (Italian.Contains(words[0]) || FirstPerson().IsMatch(words[0]) && words.Skip(1).Any(Italian.Contains) || KnownVerb().IsMatch(words[0]));
    }

    private static readonly HashSet<string> English =
    [
        "the", "and", "of", "to", "with", "this", "that", "is", "are", "for", "from", "your", "my", "it", "all", "last", "new", "old", "file's",
        "create", "delete", "remove", "close", "open", "run", "list", "show", "get", "set", "check", "find", "copy", "move", "rename", "start", "stop", "kill", "undo", "make",
    ];

    private static readonly HashSet<string> Italian =
    [
        "il", "lo", "la", "i", "gli", "le", "l", "un", "uno", "una", "di", "del", "dello", "della", "dei", "degli", "delle", "a", "al", "allo", "alla", "ai", "agli", "alle",
        "da", "dal", "dalla", "in", "nel", "nella", "nei", "nelle", "su", "sul", "sullo", "sulla", "sui", "sulle", "con", "per", "tra", "fra", "e", "o", "che", "non", "tutto", "tutti", "tutte",
        "posso", "vuoi", "devo", "faccio", "ti", "mi", "lo", "li",
    ];

    /// <summary>Code, paths, links, options: fine on the screen, not for the ear.</summary>
    [GeneratedRegex(@"[\\/`$|<>{}=*_;\[\]]|://|\s-\w|\w+-\w+\s-|[A-Z][a-z]+-[A-Z]")]
    private static partial Regex NotForTheEar();

    [GeneratedRegex(@"[a-zàèéìòù]+")]
    private static partial Regex Word();

    [GeneratedRegex(@"^[a-z]{2,}o$")]
    private static partial Regex FirstPerson();

    [GeneratedRegex("^(apro|chiudo|creo|cancello|elimino|sposto|copio|rinomino|metto|tolgo|avvio|fermo|spengo|riavvio|installo|disinstallo|aggiorno|scarico|mando|invio|cambio|salvo|cerco|scrivo|modifico|svuoto|termino|eseguo|abbasso|alzo|blocco|sblocco|attivo|disattivo|imposto|lancio|preparo|sistemo|pulisco|guardo|controllo|leggo)$")]
    private static partial Regex KnownVerb();
}
