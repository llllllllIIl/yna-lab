using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace YnaLab.Bridge.Chats;

/// <summary>Small operations on text that will be read by a person.</summary>
internal static partial class Words
{
    private static readonly char[] Plain = BuildPlain();

    /// <summary>At most <paramref name="max"/> characters, never half an emoji.</summary>
    public static string Cut(string text, int max)
    {
        if (text.Length <= max) return text;
        return text[..(char.IsHighSurrogate(text[max - 1]) ? max - 1 : max)];
    }

    /// <summary>One line without the signs of markdown, shortened at a word with "…".</summary>
    public static string Preview(string text, int max)
    {
        // Four times the length is plenty to fill one line, and keeps the work small on long texts.
        var line = Cut(text, max * 4);
        line = CodeBlocks().Replace(line, " ");
        line = Links().Replace(line, "$1");
        line = LineMarks().Replace(line, "");
        line = Marks().Replace(line, "");
        line = Spaces().Replace(line, " ").Trim();
        if (line.Length <= max) return line;
        line = Cut(line, max);
        var space = line.LastIndexOf(' ');
        return (space > max * 2 / 3 ? line[..space] : line).TrimEnd(' ', ',', ';', ':', '.') + "…";
    }

    /// <summary>Lower case and without accents, letter by letter: positions stay the same.</summary>
    public static string Fold(string text) => string.Create(text.Length, text, static (to, from) =>
    {
        for (var i = 0; i < to.Length; i++) to[i] = Plain[from[i]];
    });

    /// <summary>Where a word already folded appears in a text as it is, or -1.</summary>
    public static int Find(string text, string folded)
    {
        for (var i = 0; i <= text.Length - folded.Length; i++)
        {
            var same = 0;
            while (same < folded.Length && Plain[text[i + same]] == folded[same]) same++;
            if (same == folded.Length) return i;
        }
        return -1;
    }

    private static char[] BuildPlain()
    {
        var plain = new char[char.MaxValue + 1];
        for (var i = 0; i < plain.Length; i++)
        {
            var c = (char)i;
            // Letters with accents live in these two blocks; elsewhere taking letters apart would change them.
            if (i is >= 0xC0 and < 0x250 or >= 0x1E00 and < 0x1F00)
            {
                var apart = c.ToString().Normalize(NormalizationForm.FormD);
                if (CharUnicodeInfo.GetUnicodeCategory(apart[0]) != UnicodeCategory.NonSpacingMark) c = apart[0];
            }
            plain[i] = c is '’' ? '\'' : char.ToLowerInvariant(c);
        }
        return plain;
    }

    [GeneratedRegex("```.*?(```|\\z)", RegexOptions.Singleline)]
    private static partial Regex CodeBlocks();

    [GeneratedRegex(@"!?\[([^\]]*)\]\([^)]*\)")]
    private static partial Regex Links();

    [GeneratedRegex(@"^\s*(#{1,6}|[-*>]|\d+\.)\s+", RegexOptions.Multiline)]
    private static partial Regex LineMarks();

    [GeneratedRegex(@"\*\*|__|`")]
    private static partial Regex Marks();

    [GeneratedRegex(@"\s+")]
    private static partial Regex Spaces();
}
