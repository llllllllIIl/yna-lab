using System.Globalization;

namespace YnaLab.Bridge.Call;

/// <summary>Days and hours the way an Italian says them.</summary>
public static class SpokenTime
{
    private static readonly CultureInfo Italian = CultureInfo.GetCultureInfo("it-IT");

    /// <summary>Monday first; numbers as in the contract, 1 = Sunday.</summary>
    private static readonly (int Number, string Name)[] Week =
        [(2, "lunedì"), (3, "martedì"), (4, "mercoledì"), (5, "giovedì"), (6, "venerdì"), (7, "sabato"), (1, "domenica")];

    /// <summary>alle 15, all'una e 30, a mezzogiorno.</summary>
    public static string At(TimeOnly time) => Hour(time, "alle ", "all'", "a ");

    /// <summary>delle 15, dell'una e 30, di mezzogiorno.</summary>
    public static string Of(TimeOnly time) => Hour(time, "delle ", "dell'", "di ");

    private static string Hour(TimeOnly time, string many, string one, string none)
    {
        var hour = time switch
        {
            { Hour: 0 } => none + "mezzanotte",
            { Hour: 12, Minute: 0 } => none + "mezzogiorno",
            { Hour: 1 } => one + "una",
            _ => many + time.Hour,
        };
        return time.Minute == 0 ? hour : $"{hour} e {time.Minute}";
    }

    public static string Day(DateOnly day, DateOnly today) => (day.DayNumber - today.DayNumber) switch
    {
        -1 => "ieri",
        0 => "oggi",
        1 => "domani",
        2 => "dopodomani",
        _ => day.ToString(day.Year == today.Year ? "dddd d MMMM" : "dddd d MMMM yyyy", Italian),
    };

    /// <summary>Empty when it does not repeat.</summary>
    public static string Weekdays(IReadOnlyCollection<int> weekdays)
    {
        var days = Week.Where(d => weekdays.Contains(d.Number)).ToList();
        return days switch
        {
            [] => "",
            { Count: 7 } => "tutti i giorni",
            _ when days.SequenceEqual(Week[..5]) => "dal lunedì al venerdì",
            _ when days.SequenceEqual(Week[5..]) => "sabato e domenica",
            _ => "ogni " + And(days.Select(d => d.Name).ToList()),
        };
    }

    /// <summary>a, b e c.</summary>
    public static string And(IReadOnlyList<string> items) =>
        items.Count < 2 ? string.Concat(items) : string.Join(", ", items.SkipLast(1)) + " e " + items[^1];
}
