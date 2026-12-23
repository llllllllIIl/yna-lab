namespace YnaLab.Bridge.Call;

/// <summary>What the phone shows while Claude uses a tool.</summary>
internal static class Activities
{
    public static readonly (string Kind, string Text) SlowLink = ("other", "Il collegamento con Claude è lento, riprovo");

    public static (string Kind, string Text) Of(string tool)
    {
        var own = tool.StartsWith(ApprovalWriter.ToolPrefix, StringComparison.Ordinal) ? tool[ApprovalWriter.ToolPrefix.Length..] : null;
        return (own ?? tool) switch
        {
            "screenshot" => ("screen", "Guardo lo schermo del PC"),
            "pc_windows" => ("screen", "Guardo cosa è aperto sul PC"),
            "click" or "type_text" or "key" or "scroll" => ("screen", "Uso il PC"),
            "phone_screenshot" => ("phone", "Guardo il tuo iPhone"),
            "app_open" => ("phone", "Apro la pagina nell'app"),
            "chats_list" or "chat_read" => ("chats", "Leggo le tue chat"),
            "chats_search" => ("chats", "Cerco nelle tue chat"),
            "chat_images" => ("chats", "Guardo le immagini della chat"),
            "chat_show_on_phone" => ("chats", "Ti mostro la chat"),
            "chat_send" => ("chats", "Preparo il messaggio"),
            "agenda_list" or "agenda_add" or "agenda_update" or "agenda_delete" => ("agenda", "Guardo l'agenda"),
            "alarms_list" or "alarm_add" or "alarm_set_enabled" or "alarm_delete" => ("agenda", "Guardo le sveglie"),
            "WebSearch" => ("web", "Cerco sul web"),
            "WebFetch" => ("web", "Leggo una pagina web"),
            "Read" or "Glob" or "Grep" => ("files", "Guardo i file"),
            "Edit" or "Write" => ("files", "Preparo il file"),
            "PowerShell" => ("command", "Preparo un comando"),
            _ => ("other", "Ci lavoro"),
        };
    }
}
