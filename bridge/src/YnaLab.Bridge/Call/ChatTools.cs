using System.ComponentModel;
using System.Text.Json;
using ModelContextProtocol.Protocol;
using ModelContextProtocol.Server;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Call;

/// <summary>The other chats of Claude on this PC, for the Claude of a call: reading is free, writing has been approved before.</summary>
[McpServerToolType]
internal sealed class ChatTools(IChatCatalog chats, IChatReplies replies, CurrentCall current, TimeProvider time)
{
    private const int LongestSentence = 220, LongestMessage = 1200, LongestPassage = 300, PictureWidth = 1280, LookedAt = 40;
    private const string WhichChat = "Titolo (anche solo una parte), numero dell'ultimo elenco, id, oppure 'aperta' per quella che l'utente ha sul telefono";

    [McpServerTool(Name = "chats_list", ReadOnly = true), Description("Le chat di Claude sul PC: prima quelle aperte, poi le più recenti, con lo stato e le ultime frasi.")]
    public CallToolResult List(
        [Description("Parole del titolo o dei messaggi")] string? query = null,
        [Description("working, needs_approval, asks, done o closed")] string? state = null,
        int limit = 10)
    {
        if (current.Find() is not { } call) return Reply.NoCall;
        var many = Math.Clamp(limit, 1, LookedAt);
        var found = chats.List(string.IsNullOrWhiteSpace(query) ? null : query, state is null ? many : LookedAt)
            .Where(c => state is null || JsonNamingPolicy.SnakeCaseLower.ConvertName(c.State.ToString()) == state).Take(many).ToList();
        call.Memory.Number(found);
        return found.Count == 0
            ? Reply.Text("Nessuna chat.")
            : Reply.Text(Material.Wrap("elenco delle chat", string.Join('\n', found.Select((c, i) => $"{i + 1}. {Describe(c)}"))));
    }

    [McpServerTool(Name = "chat_read", ReadOnly = true), Description("Legge gli ultimi messaggi di una chat del PC.")]
    public CallToolResult Read([Description(WhichChat)] string chat, [Description("Quanti messaggi")] int last = 6)
    {
        if (current.Find() is not { } call) return Reply.NoCall;
        if (One(call, chat, out var problem) is not { } one) return problem!;
        if (chats.Messages(one.Id, Math.Clamp(last, 1, 20)) is not { } page) return Reply.Error(ChatApproval.NotFound(chat));
        var messages = page.Messages.Select(m => $"{ChatWords.Who(m.Role)}, {ChatWords.Ago(time.GetUtcNow() - m.At)}: {Material.Cut(m.Text, LongestMessage)}{Pictures(m)}");
        return Reply.Text(Material.Wrap($"chat {ChatApproval.Title(one)}", $"{Describe(one)}\n\n{string.Join("\n\n", messages)}"));
    }

    [McpServerTool(Name = "chats_search", ReadOnly = true), Description("Cerca una cosa detta in passato in tutte le chat del PC.")]
    public CallToolResult Search(string text, int limit = 8)
    {
        if (current.Find() is null) return Reply.NoCall;
        var hits = chats.Search(text, Math.Clamp(limit, 1, 20));
        return hits.Count == 0
            ? Reply.Text("Niente: prova con altre parole.")
            : Reply.Text(Material.Wrap("ricerca nelle chat", string.Join('\n', hits.Select(h =>
                $"«{Material.Line(h.Title, 80)}» (id {h.ChatId}), {ChatWords.Who(h.Role)}, {ChatWords.Ago(time.GetUtcNow() - h.At)}: {Material.Line(h.Passage, LongestPassage)}"))));
    }

    [McpServerTool(Name = "chat_images", ReadOnly = true), Description("Guarda le ultime immagini che Claude ha mostrato in una chat del PC.")]
    public async Task<CallToolResult> Images([Description(WhichChat)] string chat, [Description("Quante, al massimo 4")] int limit = 2, CancellationToken ct = default)
    {
        if (current.Find() is not { } call) return Reply.NoCall;
        if (One(call, chat, out var problem) is not { } one) return problem!;
        var shown = chats.Messages(one.Id, LookedAt)?.Messages.SelectMany(m => m.Images).TakeLast(Math.Clamp(limit, 1, 4)).ToList() ?? [];
        var jpegs = new List<byte[]>();
        var names = new List<string>();
        foreach (var image in shown)
        {
            if (await chats.ImageAsync(one.Id, image.Id, PictureWidth, ct) is not { } jpeg) continue;
            jpegs.Add(jpeg);
            names.Add(Name(image));
        }
        return jpegs.Count == 0
            ? Reply.Text("In questa chat non ci sono immagini da vedere.")
            : Reply.Pictures(jpegs, Material.Wrap($"immagini della chat {ChatApproval.Title(one)}", $"Nell'ordine: {string.Join(", ", names)}"));
    }

    [McpServerTool(Name = "chat_show_on_phone"), Description("Apre una chat del PC sul telefono dell'utente, se vuoi su una sua immagine.")]
    public CallToolResult Show([Description(WhichChat)] string chat, [Description("Numero dell'immagine, da chat_images o chat_read")] string? image = null)
    {
        if (current.Find() is not { } call) return Reply.NoCall;
        if (One(call, chat, out var problem) is not { } one) return problem!;
        call.ShowChat(one.Id, string.IsNullOrWhiteSpace(image) ? null : image);
        return Reply.Text($"Sul telefono si apre «{ChatApproval.Title(one)}».");
    }

    [McpServerTool(Name = "chat_send"), Description("Scrive in una chat del PC a nome dell'utente. Prima il telefono gli legge il messaggio e aspetta il suo sì.")]
    public async Task<CallToolResult> Send(
        [Description(WhichChat)] string chat,
        [Description("Le parole dell'utente, messe in ordine")] string text,
        [Description("Non usarlo: lo decide il programma")] string via = "auto",
        CancellationToken ct = default)
    {
        if (current.Find() is not { } call) return Reply.NoCall;
        if (One(call, chat, out var problem) is not { } one) return problem!;
        try
        {
            await replies.SendAsync(one.Id, text, via, Guid.NewGuid().ToString(), ct);
            return Reply.Text($"Messaggio inviato a «{ChatApproval.Title(one)}». La risposta arriva in quella chat: per saperla, più tardi usa chat_read.");
        }
        catch (ReplyRefusedException ex)
        {
            return Reply.Error($"Non inviato: {ex.Message}");
        }
    }

    private static ChatInfo? One(PhoneCall call, string name, out CallToolResult? problem)
    {
        var found = call.Memory.FindChat(name);
        problem = found.Count switch
        {
            0 => Reply.Error(ChatApproval.NotFound(name)),
            1 => null,
            _ => Reply.Error(ChatApproval.Several(found)),
        };
        return problem is null ? found[0] : null;
    }

    private string Describe(ChatInfo chat)
    {
        var parts = new List<string> { $"«{ChatApproval.Title(chat)}» (progetto {Material.Line(chat.Project, 60)}): {ChatWords.State(chat)}, {ChatWords.Ago(time.GetUtcNow() - chat.Since)}" };
        if (chat.Images > 0) parts.Add(chat.Images == 1 ? "Un'immagine da vedere" : $"{chat.Images} immagini da vedere");
        if (chat.LastUser is { Length: > 0 } user) parts.Add($"L'utente ha scritto: «{Material.Line(user, LongestSentence)}»");
        if (chat.LastClaude is { Length: > 0 } claude) parts.Add($"Claude ha scritto: «{Material.Line(claude, LongestSentence)}»");
        foreach (var item in chat.Question?.Items ?? [])
            parts.Add($"Chiede: {Material.Line(item.Text, LongestSentence)} ({string.Join("; ", item.Options.Select(o => Material.Line(o.Label, 60)))})");
        return string.Join(". ", parts);
    }

    private static string Pictures(ChatMessage message) =>
        message.Images.Count == 0 ? "" : $"\n[{string.Join(", ", message.Images.Select(Name))}]";

    private static string Name(ChatImage image) => $"immagine {image.Id}" + (string.IsNullOrWhiteSpace(image.Caption) ? "" : $" «{Material.Line(image.Caption, 80)}»");
}
