namespace YnaLab.Bridge.Chats;

/// <summary>A message that the user sends to an open chat goes through another Claude: this line says who really wrote it.</summary>
internal static class OwnNote
{
    private const string Signature = "Messaggio scritto dall'utente sul suo iPhone (YNA Lab):\n";

    public static string Sign(string text) => Signature + text;

    public static bool IsOwn(string? text) => text?.StartsWith(Signature, StringComparison.Ordinal) == true;

    public static string Strip(string text) => IsOwn(text) ? text[Signature.Length..] : text;
}
