using System.Text.Json;
using System.Text.Json.Nodes;

namespace YnaLab.Bridge.Call;

public abstract record ApprovalPlan;

/// <summary>To ask the user. Input: exactly what will be done if the answer is yes.</summary>
public sealed record Ask(string Question, string Details, Risk Risk, JsonObject Input) : ApprovalPlan;

/// <summary>Not even to be asked: Claude has to correct the request.</summary>
public sealed record Refuse(string Message) : ApprovalPlan;

/// <summary>
/// Turns what Claude wants to do into a question that says what will really happen.
/// The tools of the bridge have their own words; Claude's are used only for commands, and corrected when they hide something.
/// </summary>
public sealed class ApprovalWriter(string workspace)
{
    public const int MaxDetails = 4000;
    public const string ToolPrefix = "mcp__ynalab__";
    private const string OnScreen = "Lo vedi sullo schermo.";

    public ApprovalPlan Write(string tool, JsonElement input, CallMemory memory) => tool switch
    {
        "PowerShell" or "Bash" => Command(input),
        "Write" or "Edit" => FileChange(tool == "Write", input),
        "WebFetch" when Uri.TryCreate(Json.Text(input, "url"), UriKind.Absolute, out var url) && url.Scheme is "http" or "https" =>
            new Ask($"Leggo una pagina del sito {SiteName(url)}?", url.AbsoluteUri, Risk.Normal, Json.Copy(input)),
        ToolPrefix + "chat_send" => ChatApproval.Send(input, memory),
        ToolPrefix + "agenda_add" => AgendaApproval.Add(input, memory),
        ToolPrefix + "agenda_update" => AgendaApproval.Update(input, memory),
        ToolPrefix + "agenda_delete" => AgendaApproval.Delete(input, memory),
        ToolPrefix + "alarm_add" => AlarmApproval.Add(input),
        ToolPrefix + "alarm_set_enabled" => AlarmApproval.SetEnabled(input, memory),
        ToolPrefix + "alarm_delete" => AlarmApproval.Delete(input, memory),
        ToolPrefix + "click" => InputApproval.Click(input),
        ToolPrefix + "type_text" => InputApproval.TypeText(input),
        ToolPrefix + "key" => InputApproval.Key(input),
        ToolPrefix + "scroll" => InputApproval.Scroll(input),
        _ => new Ask($"Posso usare uno strumento sul PC? {OnScreen}", Shorten($"{tool} {input.GetRawText()}"), Risk.High, Json.Copy(input)),
    };

    private static Ask Command(JsonElement input)
    {
        var command = Json.Text(input, "command") ?? "";
        var verdict = CommandRisk.Of(command);
        if (command.Length > MaxDetails) verdict = verdict.Worst(RiskVerdict.High(RiskReason.Unclear)); // it cannot be shown whole
        return new Ask(CommandQuestion.Of(Json.Text(input, "description"), verdict), Shorten(command), verdict.Risk, Json.Copy(input));
    }

    private ApprovalPlan FileChange(bool whole, JsonElement input)
    {
        var path = Json.Text(input, "file_path");
        if (string.IsNullOrWhiteSpace(path)) return new Refuse("Manca il file.");
        string full;
        try { full = Path.GetFullPath(path, workspace); }
        catch (ArgumentException) { return new Refuse("Il percorso del file non è valido."); }

        var name = Path.GetFileName(full);
        var high = Opening.IsRunnable(full) || SensitivePaths.IsDelicateFile(full);
        var details = whole
            ? $"{full}\n\n{Json.Text(input, "content")}"
            : $"{full}\n\nPrima:\n{Json.Text(input, "old_string")}\n\nDopo:\n{Json.Text(input, "new_string")}";
        var question = !whole ? $"Modifico il file {name} {PlaceNames.Of(full)}?"
            : File.Exists(full) ? $"Il file {name} esiste già. Lo riscrivo da capo?"
            : $"Creo il file {name} {PlaceNames.Of(full)}?";
        return new Ask(question, Shorten(details), high || whole && File.Exists(full) ? Risk.High : Risk.Normal, Json.Copy(input));
    }

    private static string SiteName(Uri url) => url.IdnHost.StartsWith("www.", StringComparison.OrdinalIgnoreCase) ? url.IdnHost[4..] : url.IdnHost;

    /// <summary>The beginning and the end: what is dangerous often hides at the end.</summary>
    internal static string Shorten(string text) => text.Length <= MaxDetails
        ? text
        : $"{text[..(MaxDetails / 2)]}\n… (altri {text.Length - MaxDetails} caratteri) …\n{text[^(MaxDetails / 2)..]}";
}
