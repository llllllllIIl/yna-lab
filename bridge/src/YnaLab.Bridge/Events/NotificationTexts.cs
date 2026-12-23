using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Events;

/// <summary>The words of the notifications. The title of the chat is always shown next to them.</summary>
internal static class NotificationTexts
{
    public const string Approval = "Aspetta il tuo permesso per andare avanti";
    public const string Stopped = "Si è fermata prima di finire";
    private const int Longest = 160, NearTheEnd = 200;

    public static string Images(int count) => count == 1 ? "Ha un'immagine da mostrarti" : $"Ha {count} immagini da mostrarti";

    public static string Question(ChatQuestion? question) => question?.Items switch
    {
        [var only] => $"Ti chiede: {Words.Preview(only.Text, Longest)}",
        [_, ..] items => $"Ha {items.Count} domande per te",
        _ => "Aspetta una tua risposta",
    };

    /// <summary>The question at the end of a message, if there is one.</summary>
    public static string? QuestionIn(string closing)
    {
        var mark = closing.LastIndexOf('?');
        if (mark < 0 || mark < closing.Length - NearTheEnd) return null;
        var start = mark;
        while (start > 0 && !IsBetweenSentences(closing, start - 1)) start--;
        var sentence = Words.Preview(closing[start..(mark + 1)], Longest);
        return sentence.Length > 2 ? $"Ti chiede: {sentence}" : "Ti ha fatto una domanda";
    }

    /// <summary>A stop followed by a space: the one in "19:30" or "4.5" does not count.</summary>
    private static bool IsBetweenSentences(string text, int at) =>
        text[at] == '\n' || (text[at] is '.' or '!' or '?' or ':' or '…' && char.IsWhiteSpace(text[at + 1]));

    public static string Done(string? lastWords) => string.IsNullOrEmpty(lastWords) ? "Ha finito" : $"Ha finito: {Words.Preview(FirstSentence(lastWords), Longest)}";

    private static string FirstSentence(string text)
    {
        var end = text.IndexOfAny(['.', '!', '?']);
        return end > 0 && (end == text.Length - 1 || text[end + 1] == ' ') ? text[..(end + 1)] : text;
    }
}
