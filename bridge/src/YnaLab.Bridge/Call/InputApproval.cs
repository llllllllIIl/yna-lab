using System.Text.Json;
using System.Text.RegularExpressions;
using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Call;

/// <summary>Questions about the mouse and the keyboard of the PC.</summary>
internal static partial class InputApproval
{
    private const int LongestText = 160;

    /// <summary>Keys that can be taken back, or that only move around.</summary>
    private static readonly HashSet<string> Harmless =
    [
        "up", "down", "left", "right", "home", "end", "pageup", "pagedown", "tab", "escape", "f5", "f11",
        "ctrl+a", "ctrl+c", "ctrl+f", "ctrl+l", "ctrl+n", "ctrl+t", "ctrl+z", "ctrl+tab", "ctrl+shift+tab", "ctrl+home", "ctrl+end",
        "alt+tab", "alt+left", "alt+right", "shift+tab", "win+d", "win+e", "win+up", "win+down", "win+left", "win+right",
    ];

    public static Ask Click(JsonElement input)
    {
        var target = Json.Text(input, "target")?.Trim() is { Length: > 0 and <= 80 } t && !t.Contains('\n') ? t : null;
        var click = (Json.Int(input, "count") ?? 1, Json.Text(input, "button")?.ToLowerInvariant()) switch
        {
            ( > 1, _) => "doppio clic",
            (_, "right") => "clic destro",
            (_, "middle") => "clic con la rotella",
            _ => "clic",
        };
        var question = target is null ? $"Faccio {click} in un punto dello schermo del PC?" : $"Faccio {click} su «{target}»?";
        return new Ask(question, Summary("click", input), target is null || Serious().IsMatch(target) ? Risk.High : Risk.Normal, Json.Copy(input));
    }

    public static ApprovalPlan TypeText(JsonElement input)
    {
        var text = Json.Text(input, "text") ?? "";
        if (text.Length == 0) return new Refuse("Il testo è vuoto.");
        var presses = text.AsSpan().ContainsAny('\n', '\r', '\t');
        var spoken = Spaces().Replace(text, " ").Trim();
        var quoted = spoken.Length <= LongestText ? $"«{spoken}»" : $"un testo che comincia con «{spoken[..80].TrimEnd()}»";
        return new Ask($"Scrivo {quoted} {(presses ? "e premo Invio" : "dove c'è il cursore")}?", ApprovalWriter.Shorten(text), presses ? Risk.High : Risk.Normal, Json.Copy(input));
    }

    public static ApprovalPlan Key(JsonElement input)
    {
        var keys = (Json.Text(input, "combo") ?? "").ToLowerInvariant().Split('+', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        if (keys.Length == 0) return new Refuse("Manca il tasto.");
        var combo = string.Join('+', keys);
        return new Ask($"Premo {string.Join(' ', keys.Select(Name))}?", Summary("key", input), Harmless.Contains(combo) ? Risk.Normal : Risk.High, Json.Copy(input));
    }

    public static Ask Scroll(JsonElement input) =>
        new($"Scorro la pagina verso {(Json.Int(input, "amount") < 0 ? "il basso" : "l'alto")}?", Summary("scroll", input), Risk.Low, Json.Copy(input));

    private static string Summary(string tool, JsonElement input) => ToolSummary.Of(ApprovalWriter.ToolPrefix + tool, input);

    private static string Name(string key) => key switch
    {
        "ctrl" => "Control",
        "shift" => "Maiuscole",
        "win" => "Windows",
        "enter" => "Invio",
        "escape" or "esc" => "Esc",
        "delete" => "Canc",
        "backspace" => "Cancella",
        "space" => "Spazio",
        "up" => "freccia su",
        "down" => "freccia giù",
        "left" => "freccia sinistra",
        "right" => "freccia destra",
        "home" => "Inizio",
        "end" => "Fine",
        "pageup" => "Pagina su",
        "pagedown" => "Pagina giù",
        _ => char.ToUpperInvariant(key[0]) + key[1..],
    };

    [GeneratedRegex(@"\b(elimin|cancell|rimuov|svuot|scart|delet|remov|eras|discard|clear|conferm|confirm|accett|accept|ordin|order|acquist|compr|buy|purchas|pag[aho]|pay|check ?out|"
        + @"invi|send|submit|pubblic|publish|post|condivid|share|install|disinstall|uninstall|esegu|run\b|spegn|shut|riavvi|restart|chiud|close|esci|exit|quit|termin|formatt|format|ripristin|reset|"
        + @"consent|permett|allow|approv|autorizz|authori|firma|sign|trasfer|transfer|bonific|abbon|subscri|sovrascriv|replace|sostitui|ok\b|s[iì]\b|yes\b)", RegexOptions.IgnoreCase)]
    private static partial Regex Serious();

    [GeneratedRegex(@"\s+")]
    private static partial Regex Spaces();
}
