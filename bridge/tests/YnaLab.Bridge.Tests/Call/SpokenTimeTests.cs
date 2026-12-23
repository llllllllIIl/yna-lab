using YnaLab.Bridge.Call;

namespace YnaLab.Bridge.Tests.Call;

public class SpokenTimeTests
{
    private static readonly DateOnly Today = new(2026, 12, 22); // a Tuesday

    [Theory]
    [InlineData(15, 0, "alle 15")]
    [InlineData(7, 30, "alle 7 e 30")]
    [InlineData(9, 5, "alle 9 e 5")]
    [InlineData(1, 0, "all'una")]
    [InlineData(1, 15, "all'una e 15")]
    [InlineData(0, 0, "a mezzanotte")]
    [InlineData(0, 30, "a mezzanotte e 30")]
    [InlineData(12, 0, "a mezzogiorno")]
    [InlineData(12, 45, "alle 12 e 45")]
    public void Hours(int hour, int minute, string expected) => Assert.Equal(expected, SpokenTime.At(new TimeOnly(hour, minute)));

    [Theory]
    [InlineData("2026-12-22", "oggi")]
    [InlineData("2026-12-23", "domani")]
    [InlineData("2026-12-24", "dopodomani")]
    [InlineData("2026-12-21", "ieri")]
    [InlineData("2026-12-28", "lunedì 28 dicembre")]
    [InlineData("2027-01-01", "venerdì 1 gennaio 2027")]
    public void Days(string day, string expected) => Assert.Equal(expected, SpokenTime.Day(DateOnly.Parse(day), Today));

    [Theory]
    [InlineData(new int[0], "")]
    [InlineData(new[] { 2, 3, 4, 5, 6 }, "dal lunedì al venerdì")]
    [InlineData(new[] { 1, 2, 3, 4, 5, 6, 7 }, "tutti i giorni")]
    [InlineData(new[] { 1, 7 }, "sabato e domenica")]
    [InlineData(new[] { 6, 2, 4 }, "ogni lunedì, mercoledì e venerdì")]
    [InlineData(new[] { 3 }, "ogni martedì")]
    public void Repetitions(int[] weekdays, string expected) => Assert.Equal(expected, SpokenTime.Weekdays(weekdays));
}
