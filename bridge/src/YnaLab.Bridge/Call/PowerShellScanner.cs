using System.Text;
using System.Text.RegularExpressions;

namespace YnaLab.Bridge.Call;

/// <summary>A word of a command. Expands: its value is known only when it runs. Broken: quotes or escapes inside a bare word.</summary>
internal sealed record PsWord(string Text, bool Quoted, bool Expands, bool Broken)
{
    public bool IsBlock => Text == PowerShellScanner.Block;
    public bool IsParameter => !Quoted && Text.Length > 1 && Text[0] == '-' && char.IsLetter(Text[1]);
}

internal sealed record PsRedirect(bool Append, string Target);

/// <summary>One command (or expression) between separators. Called: started with the &amp; operator. Methods: what it invokes on objects.</summary>
internal sealed record PsStatement(IReadOnlyList<PsWord> Words, bool Called, bool InTable, IReadOnlyList<PsRedirect> Redirects, IReadOnlyList<string> Methods);

/// <summary>
/// Splits a PowerShell text into all the commands it can run, also the ones inside blocks, parentheses and strings.
/// It does not have to understand everything: what it cannot read is reported as unreadable.
/// </summary>
internal sealed partial class PowerShellScanner
{
    public const string Block = "{}";
    public const string UnknownMethod = "?";
    private const int MaxDepth = 30;

    private sealed class UnreadableException : Exception;

    private readonly string _text;
    private readonly List<PsStatement> _found = [];
    private int _at;

    private PowerShellScanner(string text) => _text = text;

    /// <summary>Null when the text is not complete or uses something this scanner does not know.</summary>
    public static IReadOnlyList<PsStatement>? Scan(string command)
    {
        var scanner = new PowerShellScanner(Normalize(command));
        try
        {
            scanner.Statements(end: null, inTable: false, depth: 0);
            return scanner._found;
        }
        catch (UnreadableException)
        {
            return null;
        }
    }

    /// <summary>PowerShell accepts typographic quotes and dashes as the plain ones.</summary>
    private static string Normalize(string s)
    {
        var sb = new StringBuilder(s.Length);
        foreach (var c in s)
        {
            sb.Append(c switch
            {
                '\u2018' or '\u2019' or '\u201A' or '\u201B' => '\'',
                '\u201C' or '\u201D' or '\u201E' => '"',
                '\u2013' or '\u2014' or '\u2015' => '-',
                '\r' => '\n',
                _ => c,
            });
        }
        return sb.ToString();
    }

    private bool Has(int offset, char c) => _at + offset < _text.Length && _text[_at + offset] == c;

    private void Statements(char? end, bool inTable, int depth)
    {
        if (depth > MaxDepth) throw new UnreadableException();
        var current = new Draft(inTable);
        while (true)
        {
            if (_at >= _text.Length)
            {
                if (end is not null) throw new UnreadableException();
                current.Close(_found);
                return;
            }
            var c = _text[_at];
            if (c == end)
            {
                current.Close(_found);
                _at++;
                return;
            }
            switch (c)
            {
                case ')' or '}' or '<' when !(c == '<' && Has(1, '#')):
                    throw new UnreadableException();
                case '<' when current.InWord || !StartsComment():
                case '#' when !current.InWord && !StartsComment():
                    throw new UnreadableException(); // inside a word it is not a comment, and what follows runs
                case '<':
                    Skip("#>");
                    break;
                case '#' when !current.InWord:
                    while (_at < _text.Length && _text[_at] != '\n') _at++;
                    break;
                case '\n' or ';' or '|':
                    current.Close(_found);
                    current = new Draft(inTable);
                    _at++;
                    break;
                case '&':
                    if (!Has(1, '&') && current.IsEmpty) { current.Called = true; _at++; break; }
                    current.Close(_found);
                    current = new Draft(inTable);
                    _at += Has(1, '&') ? 2 : 1;
                    break;
                case var _ when char.IsWhiteSpace(c):
                    current.EndWord();
                    _at++;
                    break;
                case '(':
                    current.OpenParenthesis();
                    _at++;
                    Statements(')', inTable: false, depth + 1);
                    current.Expand("$()");
                    break;
                case '{':
                    var table = current.TakeTableMark();
                    current.EndWord();
                    _at++;
                    Statements('}', table, depth + 1);
                    current.AddWord(new PsWord(Block, false, false, false));
                    break;
                case '\'' or '"' when current.HasOnlyAt && Has(1, '\n'):
                    HereString(current, c, depth);
                    break;
                case '\'':
                    current.Quote(SingleQuoted(), expands: false);
                    break;
                case '"':
                    var (text, expands) = DoubleQuoted(depth);
                    current.Quote(text, expands);
                    break;
                case '`':
                    if (_at + 1 >= _text.Length) throw new UnreadableException();
                    // -a`; and -a` at the end of a line finish the command all the same.
                    if (char.IsPunctuation(_text[_at + 1]) || char.IsSymbol(_text[_at + 1]) || current.InWord && _text[_at + 1] == '\n') throw new UnreadableException();
                    if (_text[_at + 1] == '\n') current.EndWord(); else current.Escape(_text[_at + 1]);
                    _at += 2;
                    break;
                case '$' when Has(1, '{'):
                    var close = _text.IndexOf('}', _at);
                    if (close < 0) throw new UnreadableException();
                    if (_text.AsSpan(_at, close - _at).ContainsAny(' ', '\t', '\n')) throw new UnreadableException(); // can be a block
                    current.Variable(_text[(_at + 2)..close]);
                    _at = close + 1;
                    break;
                case '>':
                    Redirect(current);
                    break;
                case '=' when current.TakesAssignment:
                    current.Assign();
                    _at++;
                    break;
                default:
                    current.Append(c);
                    _at++;
                    break;
            }
        }
    }

    private bool StartsComment() => _at == 0 || char.IsWhiteSpace(_text[_at - 1]) || _text[_at - 1] is ';' or '|' or '&' or '(' or ')' or '{' or '}';

    private void Skip(string mark)
    {
        var end = _text.IndexOf(mark, _at + 2, StringComparison.Ordinal);
        if (end < 0) throw new UnreadableException();
        _at = end + mark.Length;
    }

    private void Redirect(Draft current)
    {
        _at++;
        var append = Has(0, '>');
        if (append) _at++;
        current.DropStreamNumber();
        if (Has(0, '&')) { _at += 2; return; } // 2>&1 joins two streams, nothing is written
        current.EndWord();
        current.Redirect = append;
    }

    private string SingleQuoted()
    {
        var sb = new StringBuilder();
        for (_at++; _at < _text.Length; _at++)
        {
            if (_text[_at] != '\'') { sb.Append(_text[_at]); continue; }
            if (!Has(1, '\'')) { _at++; return sb.ToString(); }
            sb.Append('\'');
            _at++;
        }
        throw new UnreadableException();
    }

    private (string Text, bool Expands) DoubleQuoted(int depth)
    {
        var sb = new StringBuilder();
        var expands = false;
        _at++;
        while (_at < _text.Length)
        {
            var c = _text[_at];
            switch (c)
            {
                case '"' when Has(1, '"'):
                    sb.Append('"');
                    _at += 2;
                    break;
                case '"':
                    _at++;
                    return (sb.ToString(), expands);
                case '`' when _at + 1 < _text.Length:
                    sb.Append(_text[_at + 1]);
                    _at += 2;
                    break;
                case '$':
                    expands = true;
                    sb.Append(c);
                    _at++;
                    if (!Has(0, '(')) break;
                    _at++;
                    Statements(')', inTable: false, depth + 1);
                    break;
                default:
                    sb.Append(c);
                    _at++;
                    break;
            }
        }
        throw new UnreadableException();
    }

    private void HereString(Draft current, char quote, int depth)
    {
        var end = _text.IndexOf($"\n{quote}@", _at + 1, StringComparison.Ordinal);
        if (end < 0) throw new UnreadableException();
        var body = _text[(_at + 1)..end];
        if (quote == '"' && body.Contains("$(", StringComparison.Ordinal))
        {
            var inner = new PowerShellScanner("\"" + body.Replace("\"", "\"\"") + "\"");
            inner.Statements(end: null, inTable: false, depth + 1);
            _found.AddRange(inner._found);
        }
        current.TakeTableMark(); // the @ that opens it
        current.Quote(body, expands: quote == '"' && body.Contains('$'));
        _at = end + 3;
    }

    /// <summary>The statement being read.</summary>
    private sealed partial class Draft(bool inTable)
    {
        private readonly List<PsWord> _words = [];
        private readonly List<PsRedirect> _redirects = [];
        private readonly List<string> _methods = [];
        private readonly StringBuilder _word = new();
        private readonly StringBuilder _bareTail = new();
        private bool _quoted, _expands, _broken;

        public bool Called { get; set; }
        /// <summary>Set after a redirection sign: the next word is the file. True when it appends.</summary>
        public bool? Redirect { get; set; }
        public bool InWord { get; private set; }
        public bool IsEmpty => !InWord && _words.Count == 0 && !Called;
        public bool HasOnlyAt => InWord && !_quoted && _word.Length == 1 && _word[0] == '@';
        public bool TakesAssignment =>
            !InWord || !_quoted && (inTable && _words.Count == 0 || _word[0] is '$' or '[' || _word.ToString() is "+" or "-" or "*" or "/" or "%" or "??");

        public void Append(char c)
        {
            if (InWord && _quoted && _bareTail.Length == 0 && c is not ('.' or ':' or '[' or ',' or '+')) _broken = true;
            InWord = true;
            _word.Append(c);
            _bareTail.Append(c);
            if (c == '$') _expands = true;
        }

        public void Escape(char c)
        {
            Append(c);
            _broken = true;
        }

        public void Variable(string name)
        {
            InWord = true;
            _word.Append('$').Append(name);
            _bareTail.Append('$').Append(name);
            _expands = true;
        }

        public void Quote(string text, bool expands)
        {
            if (InWord) _broken = true; else _quoted = true;
            InWord = true;
            _word.Append(text);
            _bareTail.Clear();
            _expands |= expands;
        }

        public void Expand(string placeholder)
        {
            InWord = true;
            _word.Append(placeholder);
            _bareTail.Clear();
            _expands = true;
        }

        /// <summary>A parenthesis attached to a member name is a method call.</summary>
        public void OpenParenthesis()
        {
            var tail = _bareTail.ToString();
            if (!InWord || HasOnlyAt || tail.EndsWith('$') || TypeName().IsMatch(_word.ToString())) return; // @(…), $(…), [int](…)
            var dot = Math.Max(tail.LastIndexOf('.'), tail.LastIndexOf(':'));
            var name = tail[(dot + 1)..];
            if (dot >= 0 && name.Length > 0 && name.All(c => char.IsLetterOrDigit(c) || c == '_')) _methods.Add(name);
            else if (_quoted || _broken || _word[0] is '$' or '[' or '.' or ':') _methods.Add(UnknownMethod);
        }

        public bool TakeTableMark()
        {
            if (!HasOnlyAt) return false;
            ClearWord();
            return true;
        }

        public void DropStreamNumber()
        {
            if (InWord && !_quoted && (_word.ToString() == "*" || _word.ToString().All(char.IsAsciiDigit))) ClearWord();
        }

        public void Assign()
        {
            while (_word.Length > 1 && _word[^1] is '+' or '-' or '*' or '/' or '%' or '?') _word.Length--;
            EndWord();
            AddWord(new PsWord("=", false, false, false));
        }

        public void AddWord(PsWord word) => _words.Add(word);

        public void EndWord()
        {
            if (!InWord) return;
            var text = _word.ToString();
            if (Redirect is { } append)
            {
                _redirects.Add(new PsRedirect(append, text));
                Redirect = null;
            }
            else
            {
                _words.Add(new PsWord(text, _quoted, _expands, _broken));
            }
            ClearWord();
        }

        private void ClearWord()
        {
            _word.Clear();
            _bareTail.Clear();
            InWord = _quoted = _expands = _broken = false;
        }

        public void Close(List<PsStatement> found)
        {
            EndWord();
            if (Redirect is not null) throw new UnreadableException(); // a redirection without a file
            if (_words.Count > 0 || Called || _redirects.Count > 0) found.Add(new PsStatement(_words, Called, inTable, _redirects, _methods));
        }

        [GeneratedRegex(@"^\[[\w.\[\]]+\]$")]
        private static partial Regex TypeName();
    }
}
