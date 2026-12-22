namespace YnaLab.Bridge.Chats;

/// <summary>Why Claude stopped, in words for the user (docs/api.md, "Calls with Claude", uses the same reasons).</summary>
internal static class Failures
{
    public static string Sentence(string? error) => error switch
    {
        "authentication_failed" => "Claude sul PC ha perso l'accesso. Aprilo e accedi di nuovo.",
        "rate_limit" => "Hai finito l'uso di Claude per ora. Riprova più tardi.",
        "overloaded" or "server_error" => "Claude in questo momento non risponde. Riprova tra poco.",
        _ => "Claude si è fermato per un errore.",
    };
}
