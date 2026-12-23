using System.Text;

namespace YnaLab.Bridge.Call;

/// <summary>
/// Turns the text that Claude is still writing into sentences ready to be spoken, each one as early as possible.
/// Not thread safe.
/// </summary>
public sealed class SentenceCutter
{
    /// <summary>Shorter pieces ("Sì.") join the next sentence: alone they sound broken.</summary>
    private const int Shortest = 12;
    private const int Longest = 240;
    private const string Fence = "```";
    private const string Marks = ".!?…";
    private const string Closers = "\"'»”’)]*_";

    private static readonly HashSet<string> Abbreviations = new(StringComparer.OrdinalIgnoreCase)
    {
        "es", "sig", "sigg", "sig.ra", "sig.na", "dott", "dott.ssa", "dr", "prof", "prof.ssa", "ing", "avv", "arch", "geom", "rag", "on",
        "st", "mr", "mrs", "art", "n", "nr", "num", "pag", "pagg", "cap", "fig", "vol", "cfr", "vs", "tel", "ca", "min", "max", "p.es", "c.so", "v.le",
    };

    private readonly StringBuilder _waiting = new();
    private bool _first = true;

    /// <summary>Adds what has just arrived and returns the sentences that are now complete.</summary>
    public IReadOnlyList<string> Add(string text)
    {
        _waiting.Append(text);
        return Take(final: false);
    }

    /// <summary>The block of text is over: whatever is left is said now.</summary>
    public IReadOnlyList<string> Flush()
    {
        var rest = Take(final: true);
        Reset();
        return rest;
    }

    public void Reset()
    {
        _waiting.Clear();
        _first = true;
    }

    private List<string> Take(bool final)
    {
        var pieces = new List<string>();
        while (_waiting.Length > 0)
        {
            var text = _waiting.ToString();
            if (text.StartsWith(Fence, StringComparison.Ordinal))
            {
                var end = text.IndexOf(Fence, Fence.Length, StringComparison.Ordinal);
                if (end < 0 && !final) break; // say nothing until the code is over
                _waiting.Remove(0, end < 0 ? text.Length : end + Fence.Length);
                continue;
            }
            var cut = FindCut(text, final);
            if (cut <= 0) break;
            _waiting.Remove(0, cut);
            var piece = SpokenText.Clean(text[..cut]);
            if (piece.Length == 0) continue;
            pieces.Add(piece);
            _first = false;
        }
        return pieces;
    }

    /// <summary>How many characters make the next piece, or 0 if it is not complete yet.</summary>
    private int FindCut(string text, bool final)
    {
        for (var i = 0; i < text.Length; i++)
        {
            var c = text[i];
            if (c == '\n') return i + 1;
            if (i >= Longest) return text.LastIndexOf(' ', Longest) is > 0 and var space ? space + 1 : Longest;
            if (c == '`')
            {
                if (string.CompareOrdinal(text, i, Fence, 0, Fence.Length) == 0) return i;
                if (i + 2 >= text.Length && !final) return 0; // may become a code block
                var close = text.IndexOf('`', i + 1);
                if (close > 0 && text.IndexOf('\n', i, close - i) < 0) i = close;
                continue;
            }
            if (c is ':' or ';' or ',')
            {
                var enough = c == ',' ? (_first ? 40 : 140) : (_first ? 25 : 60); // the first words come sooner, the others sound better whole
                if (i >= enough && i + 1 < text.Length && char.IsWhiteSpace(text[i + 1])) return i + 1;
                continue;
            }
            if (!Marks.Contains(c)) continue;

            var stop = i;
            while (stop < text.Length && Marks.Contains(text[stop])) stop++;
            var after = stop;
            while (after < text.Length && Closers.Contains(text[after])) after++;
            if (after == text.Length) return final ? after : 0; // the next character decides
            if (char.IsWhiteSpace(text[after]))
            {
                var verdict = EndsHere(text, i, stop, after, final);
                if (verdict is null) return 0;
                if (verdict.Value && SpokenText.Clean(text[..after]).Length >= Shortest) return after;
            }
            i = after - 1;
        }
        return final ? text.Length : 0;
    }

    /// <summary>Whether the marks in [start, stop) end a sentence; null when the word that follows is needed to know.</summary>
    private static bool? EndsHere(string text, int start, int stop, int after, bool final)
    {
        var marks = text.AsSpan(start, stop - start);
        if (marks.ContainsAny('!', '?')) return true;
        if (marks.Length > 1 || marks[0] == '…') return start >= 60; // an ellipsis is a pause, not an end

        var word = WordBefore(text, start, out var opensLine);
        if (Abbreviations.Contains(word) || IsInitial(word)) return false;
        if (opensLine && word.All(char.IsAsciiDigit)) return false; // "1. Apri le impostazioni"

        var next = after;
        while (next < text.Length && char.IsWhiteSpace(text[next])) next++;
        if (next == text.Length) return final ? true : null;
        return !char.IsLower(text[next]); // "ecc. nel frigo" goes on, "ecc. Le compro" does not
    }

    private static string WordBefore(string text, int end, out bool opensLine)
    {
        var start = end;
        while (start > 0 && !char.IsWhiteSpace(text[start - 1]) && !"('’\"«“[*_".Contains(text[start - 1])) start--;
        var before = start;
        while (before > 0 && text[before - 1] is ' ' or '\t') before--;
        opensLine = before == 0 || text[before - 1] == '\n';
        return text[start..end];
    }

    /// <summary>"J" of J. Smith, "S.p.A" of S.p.A., "p.m" of p.m.</summary>
    private static bool IsInitial(string word) =>
        word.Length == 1 ? char.IsAsciiLetterUpper(word[0]) : word.Contains('.') && word.Split('.').All(part => part.Length == 1 && char.IsAsciiLetter(part[0]));
}
