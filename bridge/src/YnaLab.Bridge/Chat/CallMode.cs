namespace YnaLab.Bridge.Chat;

public enum CallMode { None, Pc, Phone }

public static class CallModes
{
    private const string Common =
        "Sei in una chiamata vocale con l'utente: rispondi in italiano con frasi brevi e parlate, senza elenchi, markdown, codice o emoji.";

    private const string Pc =
        "Puoi vedere lo schermo del PC con lo strumento screenshot e usarlo con click, type_text, key e scroll. Prima di ogni azione dì in una frase cosa stai per fare.";

    private const string Phone =
        "Puoi vedere lo schermo dell'iPhone dell'utente con phone_screenshot. Non puoi toccare l'iPhone: guida l'utente a voce dicendo dove toccare.";

    public static CallMode Parse(string? s) => s switch
    {
        "call-pc" => CallMode.Pc,
        "call-phone" => CallMode.Phone,
        _ => CallMode.None,
    };

    public static string? SystemPrompt(CallMode m) => m switch
    {
        CallMode.Pc => Common + " " + Pc,
        CallMode.Phone => Common + " " + Phone,
        _ => null,
    };

    /// <summary>Tools Claude may use in this mode without asking: looking is free, acting asks.</summary>
    public static string? FreeTool(CallMode m) => m switch
    {
        CallMode.Pc => "mcp__ynalab__screenshot",
        CallMode.Phone => "mcp__ynalab__phone_screenshot",
        _ => null,
    };
}
