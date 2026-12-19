namespace YnaLab.Bridge.Chat;

public enum CallMode { None, Pc, Phone, Briefing }

public static class CallModes
{
    private const string Common =
        "Sei in una chiamata vocale con l'utente: rispondi in italiano con frasi brevi e parlate, senza elenchi, markdown, codice o emoji.";

    private const string Pc =
        "Puoi vedere lo schermo del PC con lo strumento screenshot e usarlo con click, type_text, key e scroll. Prima di ogni azione dì in una frase cosa stai per fare.";

    private const string Phone =
        "Puoi vedere lo schermo dell'iPhone dell'utente con phone_screenshot. Non puoi toccare l'iPhone: guida l'utente a voce dicendo dove toccare.";

    private const string Briefing =
        "L'utente ha appena risposto alla sveglia del mattino. Dagli il buongiorno e in 6-8 frasi parlate digli: com'è la giornata con gli impegni dell'agenda nel contesto, poi un riassunto leggero delle sue chat di ieri con Claude se ci sono nel contesto. Se ieri non ci sono state chat, cerca sul web due o tre notizie del giorno e raccontale in modo generico e sereno. Alla fine chiedi se vuole altro.";

    public static CallMode Parse(string? s) => s switch
    {
        "call-briefing" => CallMode.Briefing,
        "call-pc" => CallMode.Pc,
        "call-phone" => CallMode.Phone,
        _ => CallMode.None,
    };

    public static string? SystemPrompt(CallMode m) => m switch
    {
        CallMode.Pc => Common + " " + Pc,
        CallMode.Phone => Common + " " + Phone,
        CallMode.Briefing => Common + " " + Briefing,
        _ => null,
    };

    /// <summary>Tools Claude may use in this mode without asking: looking is free, acting asks.</summary>
    public static string? FreeTool(CallMode m) => m switch
    {
        CallMode.Pc => "mcp__ynalab__screenshot",
        CallMode.Phone => "mcp__ynalab__phone_screenshot",
        CallMode.Briefing => "WebSearch",
        _ => null,
    };
}
