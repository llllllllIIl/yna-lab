using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace YnaLab.Bridge.Call;

/// <summary>Removes from a piece of text everything that makes no sense when read aloud: markdown, code, links, paths, emoji.</summary>
public static partial class SpokenText
{
    /// <summary>The words to say, or an empty string when nothing worth saying is left.</summary>
    public static string Clean(string text)
    {
        var s = CodeBlock().Replace(text, " ");
        s = Link().Replace(s, "$1");
        s = InlineCode().Replace(s, m => PlainName().IsMatch(m.Groups[1].Value) ? m.Groups[1].Value : " ");
        s = Url().Replace(s, " ");
        s = WindowsPath().Replace(s, "$1");
        s = HtmlTag().Replace(s, "");
        s = TableRule().Replace(s, "");
        s = LineMark().Replace(s, "");
        s = Dash().Replace(s, ", ");
        s = WordsOnly(s);
        s = Spaces().Replace(s, " ");
        s = SpaceBeforeMark().Replace(s, "$1");
        s = s.Trim().TrimStart(',', ';', ':', '.', '-', ' ');
        return s.Count(char.IsLetterOrDigit) < 2 ? "" : s;
    }

    private static string WordsOnly(string s)
    {
        var sb = new StringBuilder(s.Length);
        foreach (var rune in s.EnumerateRunes())
        {
            switch (rune.Value)
            {
                case '*' or '~' or '^' or '`' or '\u200D' or '\uFE0F' or '\u20E3':
                    continue;
                case '_' or '|' or '\\' or '<' or '>' or '{' or '}' or '[' or ']':
                    sb.Append(' ');
                    continue;
                case '#' when sb.Length == 0 || !char.IsLetter(sb[^1]): // C# stays, #titolo does not
                    continue;
                case '°':
                    sb.Append('°');
                    continue;
            }
            // Emoji are "other symbols"; their skin tones are "modifier symbols" outside the first plane.
            var category = Rune.GetUnicodeCategory(rune);
            if (category is UnicodeCategory.OtherSymbol or UnicodeCategory.PrivateUse or UnicodeCategory.Surrogate
                || category == UnicodeCategory.ModifierSymbol && !rune.IsBmp) continue;
            sb.Append(rune.ToString());
        }
        return sb.ToString();
    }

    [GeneratedRegex(@"```.*?(```|\z)", RegexOptions.Singleline)]
    private static partial Regex CodeBlock();

    [GeneratedRegex(@"!?\[([^\]]*)\]\([^)]*\)")]
    private static partial Regex Link();

    [GeneratedRegex("`([^`]*)`")]
    private static partial Regex InlineCode();

    [GeneratedRegex(@"^[\p{L}\d]+(?:[ -][\p{L}\d]+)?$")]
    private static partial Regex PlainName();

    /// <summary>A full stop after the address belongs to the sentence, not to the link.</summary>
    [GeneratedRegex(@"(?:https?://|www\.)[^\s<>()\[\]»""]*[^\s<>()\[\]»"".,;:!?]")]
    private static partial Regex Url();

    [GeneratedRegex(@"\b[A-Za-z]:\\(?:[^\s\\""»]+\\)*([^\s\\""»]*)")]
    private static partial Regex WindowsPath();

    [GeneratedRegex(@"</?[A-Za-z][^>]*>")]
    private static partial Regex HtmlTag();

    [GeneratedRegex(@"^[ \t]*\|?[\s:|-]*-{3,}[\s:|-]*$", RegexOptions.Multiline)]
    private static partial Regex TableRule();

    [GeneratedRegex(@"^[ \t]*(?:#{1,6}[ \t]+|>[ \t]?|[-*+•–][ \t]+|\d{1,2}[.)][ \t]+)", RegexOptions.Multiline)]
    private static partial Regex LineMark();

    [GeneratedRegex(@"\s*(?:\s[—–]\s|—|→|⇒|=>|->)\s*")]
    private static partial Regex Dash();

    [GeneratedRegex(@"\s+")]
    private static partial Regex Spaces();

    [GeneratedRegex(@"\s+([,.;:!?…])")]
    private static partial Regex SpaceBeforeMark();
}
