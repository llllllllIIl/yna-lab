namespace YnaLab.Bridge.Chats;

/// <summary>Small operations on text that will be read by a person.</summary>
internal static class Words
{
    /// <summary>At most <paramref name="max"/> characters, never half an emoji.</summary>
    public static string Cut(string text, int max)
    {
        if (text.Length <= max) return text;
        return text[..(char.IsHighSurrogate(text[max - 1]) ? max - 1 : max)];
    }
}
