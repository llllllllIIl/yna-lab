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

    public static string State(ChatInfo chat) => chat.State switch
    {
        ChatState.Working => string.IsNullOrWhiteSpace(chat.Activity) ? "sta lavorando" : $"sta lavorando: {chat.Activity}",
        ChatState.NeedsApproval => "aspetta un permesso sul PC",
        ChatState.Asks => "ha fatto una domanda",
        ChatState.Done => "ha finito e aspetta",
        _ => "chiusa",
    };
}
