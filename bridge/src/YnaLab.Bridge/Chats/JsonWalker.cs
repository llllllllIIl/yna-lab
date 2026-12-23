using System.Buffers;
using System.Globalization;
using System.Text;
using System.Text.Json;

namespace YnaLab.Bridge.Chats;

/// <summary>
/// Walks one JSON object property by property and gives each value as raw bytes, so that nothing is built
/// for the parts nobody needs (pictures of several MB, for the most part).
/// </summary>
internal ref struct JsonProperties
{
    private readonly ReadOnlySpan<byte> _json;
    private readonly bool _isObject;
    private Utf8JsonReader _reader;

    public JsonProperties(ReadOnlySpan<byte> json)
    {
        _json = json;
        if (json.IsEmpty) return;
        _reader = new Utf8JsonReader(json, Json.ReaderOptions);
        _isObject = _reader.Read() && _reader.TokenType == JsonTokenType.StartObject;
    }

    public ReadOnlySpan<byte> Name { get; private set; }

    public ReadOnlySpan<byte> Value { get; private set; }

    /// <summary>Where the value begins, counted from the start of the object.</summary>
    public int ValueStart { get; private set; }

    public bool Next()
    {
        if (!_isObject || !_reader.Read() || _reader.TokenType != JsonTokenType.PropertyName) return false;
        Name = _reader.ValueSpan;
        _reader.Read();
        ValueStart = (int)_reader.TokenStartIndex;
        _reader.Skip();
        Value = _json[ValueStart..(int)_reader.BytesConsumed];
        return true;
    }
}

/// <summary>Like <see cref="JsonProperties"/>, for the items of an array.</summary>
internal ref struct JsonItems
{
    private readonly ReadOnlySpan<byte> _json;
    private readonly bool _isArray;
    private Utf8JsonReader _reader;

    public JsonItems(ReadOnlySpan<byte> json)
    {
        _json = json;
        if (json.IsEmpty) return;
        _reader = new Utf8JsonReader(json, Json.ReaderOptions);
        _isArray = _reader.Read() && _reader.TokenType == JsonTokenType.StartArray;
    }

    public ReadOnlySpan<byte> Value { get; private set; }

    public int ValueStart { get; private set; }

    public bool Next()
    {
        if (!_isArray || !_reader.Read() || _reader.TokenType == JsonTokenType.EndArray) return false;
        ValueStart = (int)_reader.TokenStartIndex;
        _reader.Skip();
        Value = _json[ValueStart..(int)_reader.BytesConsumed];
        return true;
    }
}

/// <summary>Turns raw JSON values into .NET ones; a value of another kind gives null.</summary>
internal static class Json
{
    public static readonly JsonReaderOptions ReaderOptions = new() { MaxDepth = 256 };

    public static bool IsString(ReadOnlySpan<byte> value) => value.Length >= 2 && value[0] == '"';

    public static bool IsArray(ReadOnlySpan<byte> value) => value.Length >= 2 && value[0] == '[';

    public static bool IsTrue(ReadOnlySpan<byte> value) => value.SequenceEqual("true"u8);

    public static string? Text(ReadOnlySpan<byte> value)
    {
        if (!IsString(value)) return null;
        var inner = value[1..^1];
        return inner.Contains((byte)'\\') ? Unescape(inner) : Encoding.UTF8.GetString(inner);
    }

    public static DateTimeOffset? Time(ReadOnlySpan<byte> value) =>
        DateTimeOffset.TryParse(Text(value), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var at) ? at : null;

    /// <summary>
    /// Written by hand because Utf8JsonReader refuses a whole text for half an emoji ("\ud83d" alone),
    /// which Claude Code does write when it shortens something.
    /// </summary>
    private static string Unescape(ReadOnlySpan<byte> escaped)
    {
        var source = ArrayPool<char>.Shared.Rent(escaped.Length);
        try
        {
            var length = Encoding.UTF8.GetChars(escaped, source);
            var at = 0;
            var broken = false;
            for (var i = 0; i < length; i++)
            {
                var c = source[i];
                if (c == '\\')
                {
                    c = source[++i] switch
                    {
                        'n' => '\n',
                        't' => '\t',
                        'r' => '\r',
                        'b' => '\b',
                        'f' => '\f',
                        'u' => (char)ushort.Parse(source.AsSpan(i + 1, 4), NumberStyles.HexNumber, CultureInfo.InvariantCulture),
                        var other => other,
                    };
                    if (source[i] == 'u') i += 4;
                    broken |= char.IsSurrogate(c);
                }
                source[at++] = c;
            }
            var text = new string(source, 0, at);
            return broken ? Encoding.UTF8.GetString(Encoding.UTF8.GetBytes(text)) : text;
        }
        finally
        {
            ArrayPool<char>.Shared.Return(source);
        }
    }
}
