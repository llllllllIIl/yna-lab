using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Call;

/// <summary>What a chat is doing and who writes in it, in Italian.</summary>
internal static class ChatWords
{
    public static string Who(string role) => role switch
    {
        "user" => "Utente",
        "claude" => "Claude",
        _ => "Nota da un'altra chat",
    };

    public static string Ago(TimeSpan time) => time.TotalMinutes switch
    {
        < 1 => "adesso",
        < 2 => "un minuto fa",
        < 60 => $"{(int)time.TotalMinutes} minuti fa",
        < 120 => "un'ora fa",
        < 24 * 60 => $"{(int)time.TotalHours} ore fa",
        < 48 * 60 => "un giorno fa",
        _ => $"{(int)time.TotalDays} giorni fa",
    };

    public static string State(ChatInfo chat) => chat.State switch
    {
        ChatState.Working => string.IsNullOrWhiteSpace(chat.Activity) ? "sta lavorando" : $"sta lavorando: {chat.Activity}",
        ChatState.NeedsApproval => "aspetta un permesso sul PC",
        ChatState.Asks => "ha fatto una domanda",
        ChatState.Done => "ha finito e aspetta",
        _ => "chiusa",
    };
}
