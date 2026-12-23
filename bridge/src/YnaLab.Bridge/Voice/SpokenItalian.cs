using System.Globalization;
using System.Text.RegularExpressions;

namespace YnaLab.Bridge.Voice;

/// <summary>Writes numbers, times, dates and units the way they are said: a voice reads digits badly.</summary>
internal static partial class SpokenItalian
{
    private static readonly string[] Small =
    [
        "zero", "uno", "due", "tre", "quattro", "cinque", "sei", "sette", "otto", "nove", "dieci", "undici", "dodici", "tredici", "quattordici",
        "quindici", "sedici", "diciassette", "diciotto", "diciannove",
    ];

    private static readonly string[] Tens = ["", "", "venti", "trenta", "quaranta", "cinquanta", "sessanta", "settanta", "ottanta", "novanta"];

    private static readonly string[] Months =
        ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"];

    private static readonly Dictionary<string, (string One, string Many)> Units = new(StringComparer.Ordinal)
    {
        ["%"] = ("uno per cento", "per cento"), ["°C"] = ("un grado", "gradi"), ["°"] = ("un grado", "gradi"), ["€"] = ("un euro", "euro"), ["$"] = ("un dollaro", "dollari"),
        ["TB"] = ("un terabyte", "terabyte"), ["GB"] = ("un giga", "giga"), ["MB"] = ("un mega", "mega"), ["KB"] = ("un kilobyte", "kilobyte"), ["kB"] = ("un kilobyte", "kilobyte"),
        ["GHz"] = ("un gigahertz", "gigahertz"), ["MHz"] = ("un megahertz", "megahertz"), ["Hz"] = ("un hertz", "hertz"), ["W"] = ("un watt", "watt"),
        ["ms"] = ("un millisecondo", "millisecondi"), ["s"] = ("un secondo", "secondi"), ["min"] = ("un minuto", "minuti"), ["h"] = ("un'ora", "ore"),
        ["km"] = ("un chilometro", "chilometri"), ["m"] = ("un metro", "metri"), ["cm"] = ("un centimetro", "centimetri"), ["mm"] = ("un millimetro", "millimetri"),
        ["kg"] = ("un chilo", "chili"), ["g"] = ("un grammo", "grammi"), ["l"] = ("un litro", "litri"),
        ["fps"] = ("un fotogramma al secondo", "fotogrammi al secondo"), ["px"] = ("un pixel", "pixel"),
    };

    /// <summary>Said letter by letter in Italian.</summary>
    private static readonly Dictionary<string, string> Letters = new(StringComparer.Ordinal)
    {
        ["PC"] = "pi ci", ["CPU"] = "ci pi u", ["GPU"] = "gi pi u", ["USB"] = "u esse bi", ["PDF"] = "pi di effe", ["API"] = "a pi i", ["SSD"] = "esse esse di",
        ["HTML"] = "acca ti emme elle", ["CSS"] = "ci esse esse", ["URL"] = "u erre elle", ["TV"] = "ti vu", ["IP"] = "ai pi", ["OK"] = "okay", ["ok"] = "okay", ["Ok"] = "Okay",
    };

    private static readonly HashSet<string> Feminine =
        ["foto", "chat", "mail", "email", "app", "auto", "moto", "radio", "immagini", "parte", "versione", "sessione", "notte", "riunione", "notifica"];

    public static string Write(string text)
    {
        var s = Clock().Replace(text, m => Hour(Whole(m, 1), Whole(m, 2)));
        s = DayMonthYear().Replace(s, m => IsDay(m) ? $"{Day(Whole(m, 1))} {Months[Whole(m, 2) - 1]} {Number(Whole(m, 3))}" : m.Value);
        s = FirstOfMonth().Replace(s, "primo $1");
        s = Version().Replace(s, m => string.Join(" punto ", m.Value.Split('.').Select(Digits)));
        s = MoneyFirst().Replace(s, "$2 $1");
        s = LetterDigit().Replace(s, " ");
        s = Amount().Replace(s, Say);
        s = Acronym().Replace(s, m => Letters.GetValueOrDefault(m.Value, m.Value));
        return Spaces().Replace(s, " ").Trim();
    }

    public static string Number(long n)
    {
        if (n < 0) return "meno " + Number(-n);
        if (n >= 1_000_000_000_000) return string.Join(' ', n.ToString(CultureInfo.InvariantCulture).Select(c => Small[c - '0']));
        var words = Build(n);
        // At the end of a longer word "tre" takes the accent: ventitré.
        return words.EndsWith("tre", StringComparison.Ordinal) && words.Length > 3 && words[^4] != ' ' ? words[..^1] + "é" : words;
    }

    private static string Build(long n)
    {
        if (n < 20) return Small[n];
        if (n < 100)
        {
            var (tens, unit) = (Tens[n / 10], n % 10);
            if (unit is 1 or 8) tens = tens[..^1]; // ventuno, ventotto
            return unit == 0 ? tens : tens + Small[unit];
        }
        var rest = n % (n < 1000 ? 100 : 1000);
        if (n < 1000) return (n < 200 ? "" : Small[n / 100]) + (rest / 10 == 8 ? "cent" : "cento") + (rest == 0 ? "" : Build(rest)); // centottanta
        if (n < 1_000_000) return (n < 2000 ? "mille" : Build(n / 1000) + "mila") + (rest == 0 ? "" : Build(rest));
        var (size, one, many) = n < 1_000_000_000 ? (1_000_000L, "un milione", " milioni") : (1_000_000_000L, "un miliardo", " miliardi");
        rest = n % size;
        return (n / size == 1 ? one : Build(n / size) + many) + (rest == 0 ? "" : " e " + Build(rest));
    }

    private static string Hour(int hour, int minute)
    {
        var words = hour switch { 0 => "mezzanotte", 1 => "una", _ => Number(hour) };
        return minute switch { 0 => words, 30 => words + " e mezza", _ => $"{words} e {Number(minute)}" };
    }

    private static string Day(int day) => day == 1 ? "primo" : Number(day);

    private static bool IsDay(Match m) => Whole(m, 1) is >= 1 and <= 31 && Whole(m, 2) is >= 1 and <= 12;

    private static int Whole(Match m, int group) => int.Parse(m.Groups[group].ValueSpan, CultureInfo.InvariantCulture);

    /// <summary>"0423" and "05": one digit after the other. "12": twelve.</summary>
    private static string Digits(string digits) => digits is ['0', _, ..] || digits.Length > 12
        ? string.Join(' ', digits.Select(c => Small[c - '0']))
        : Number(long.Parse(digits, CultureInfo.InvariantCulture));

    private static string Say(Match m)
    {
        var whole = m.Groups["whole"].Value.Replace(".", "");
        var fraction = m.Groups["comma"].Value + m.Groups["dot"].Value;
        var (unit, word) = (m.Groups["unit"].Value, m.Groups["word"].Value);
        var minus = m.Groups["minus"].Length > 0 ? "meno " : "";
        if (whole == "1" && fraction.Length == 0)
        {
            if (unit.Length > 0) return minus + Units[unit].One;
            if (word.Length > 0) return minus + Article(word) + word;
        }
        var number = minus + Digits(whole) + (fraction.Length == 0 ? "" : " virgola " + Digits(fraction));
        return number + (unit.Length > 0 ? " " + Units[unit].Many : word.Length > 0 ? " " + word : "");
    }

    private static string Article(string word)
    {
        var isFeminine = word[^1] == 'a' && word is not ("programma" or "problema" or "sistema" or "tema" or "schema") || Feminine.Contains(word);
        if ("aeiou".Contains(word[0])) return isFeminine ? "un'" : "un ";
        if (isFeminine) return "una ";
        return word[0] is 'z' or 'y' || word.StartsWith("gn", StringComparison.Ordinal) || word.StartsWith("ps", StringComparison.Ordinal)
            || word is ['s', var second, ..] && !"aeiou".Contains(second) ? "uno " : "un ";
    }

    [GeneratedRegex(@"(?<![\d:.,])([01]?\d|2[0-3]):([0-5]\d)(?::[0-5]\d)?(?![\d:])")]
    private static partial Regex Clock();

    /// <summary>The year is needed: 16/9 is the shape of a picture.</summary>
    [GeneratedRegex(@"(?<![\d/])(\d{1,2})/(\d{1,2})/(\d{4})(?![\d/])")]
    private static partial Regex DayMonthYear();

    [GeneratedRegex(@"\b1°? (gennaio|febbraio|marzo|aprile|maggio|giugno|luglio|agosto|settembre|ottobre|novembre|dicembre)\b")]
    private static partial Regex FirstOfMonth();

    /// <summary>2.0.4, 1.12.3, but not 1.500.000.</summary>
    [GeneratedRegex(@"(?<![\w.,])(?!\d{1,3}(?:\.\d{3})+(?!\.?\d))\d+(?:\.\d+){2,}(?![\w])")]
    private static partial Regex Version();

    [GeneratedRegex(@"([€$])\s?(\d+(?:[.,]\d+)*)")]
    private static partial Regex MoneyFirst();

    /// <summary>MP3, H264, 3D.</summary>
    [GeneratedRegex(@"(?<=[A-Za-z])(?=\d)|(?<=(?<![A-Za-z\d.,])\d+)(?=[A-Z](?![A-Za-z]))(?!W\b)")]
    private static partial Regex LetterDigit();

    [GeneratedRegex(@"(?<![\d.,])(?<minus>(?<![\w])[-−])?(?<whole>\d{1,3}(?:\.\d{3})+|\d+)(?:,(?<comma>\d+)|\.(?<dot>\d{1,2})(?!\d))?(?:\s?(?<unit>%|°C|°|€|\$|TB|GB|MB|KB|kB|GHz|MHz|Hz|W|ms|min|km|kg|cm|mm|fps|px|h|s|m|g|l)(?![\w])|\s(?<word>[a-zàèéìòù]{3,}))?(?!\.?\d)")]
    private static partial Regex Amount();

    [GeneratedRegex(@"(?<![\w])[A-Za-z]{2,4}(?![\w])")]
    private static partial Regex Acronym();

    [GeneratedRegex(@"\s+")]
    private static partial Regex Spaces();
}
