using System.Text.Json;
using System.Text.RegularExpressions;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Call;

/// <summary>"Mando a Rendering: «…»?"</summary>
internal static partial class ChatApproval
{
    private const int ReadWhole = 160, LongestTitle = 60;

    public static ApprovalPlan Send(JsonElement input, CallMemory memory)
    {
        var text = Json.Text(input, "text")?.Trim() ?? "";
        if (text.Length == 0) return new Refuse("Il messaggio è vuoto.");
        var name = Json.Text(input, "chat") ?? "";
        var found = memory.FindChat(name);
        if (found.Count == 0) return new Refuse(NotFound(name));
        if (found.Count > 1) return new Refuse(Several(found));

        var chat = found[0];
        var way = chat.Reply.FirstOrDefault(r => r != "screen");
        if (way is null) return new Refuse($"A «{Title(chat)}» adesso non si può scrivere. Si può solo aprirla sul PC e scrivere dallo schermo.");

        var title = Title(chat);
        var spoken = Spaces().Replace(text, " ");
        var question = (way == "copy", spoken.Length <= ReadWhole) switch
        {
            (false, true) => $"Mando a {title}: «{spoken}»?",
            (false, false) => $"Mando a {title} un messaggio che comincia con «{Beginning(spoken)}»? Lo vedi tutto sullo schermo.",
            (true, true) => $"Continuo {title} in una copia, scrivendo: «{spoken}»?",
            (true, false) => $"Continuo {title} in una copia, con un messaggio che comincia con «{Beginning(spoken)}»? Lo vedi tutto sullo schermo.",
        };
        var exact = Json.Copy(input);
        exact["chat"] = chat.Id;
        exact["via"] = way; // the one that the question says
        return new Ask(question, ApprovalWriter.Shorten($"A: {title}\n\n{text}"), Risk.Normal, exact);
    }

    public static string NotFound(string name) => name.Trim().Length == 0
        ? "Manca la chat."
        : $"Nessuna chat si chiama «{name}». Guarda con chats_list o chats_search, poi chiedi all'utente se non è chiaro.";

    public static string Several(IReadOnlyList<ChatInfo> found) =>
        "Più di una chat può essere quella: "
        + string.Join("; ", found.Take(6).Select(c => $"«{Title(c)}» ({ChatWords.State(c)}, id {c.Id})"))
        + ". Chiedi all'utente quale, poi usa il suo id.";

    /// <summary>One line: a title is written by others and is read aloud.</summary>
    public static string Title(ChatInfo chat)
    {
        var title = Spaces().Replace(chat.Title, " ").Trim();
        if (title.Length == 0) return "senza titolo";
        return title.Length <= LongestTitle ? title : title[..LongestTitle].TrimEnd() + "…";
    }

    private static string Beginning(string text)
    {
        var cut = text.LastIndexOf(' ', 100);
        return text[..(cut > 40 ? cut : 100)].TrimEnd(',', '.', ' ', ':', ';');
    }

    [GeneratedRegex(@"\s+")]
    private static partial Regex Spaces();
}
