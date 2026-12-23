using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Call;

namespace YnaLab.Bridge.Tests.Call;

public class CallMemoryTests
{
    private readonly FakeChats _chats = new();
    private readonly FakeTimeProvider _time = new(FakeChats.Now);
    private readonly CallMemory _memory;

    public CallMemoryTests()
    {
        _chats.Add("a", "Rendering");
        _chats.Add("b", "Sito nuovo");
        _chats.Add("c", "Città d'arte");
        _chats.Add("d", "Rendering bagno");
        _memory = new CallMemory(_chats, _time);
    }

    private string Found(string name) => string.Join(",", _memory.FindChat(name).Select(c => c.Id));

    [Fact]
    public void By_title_ignoring_case_and_accents()
    {
        Assert.Equal("a", Found("rendering")); // the exact title wins over the longer one
        Assert.Equal("c", Found("CITTA D'ARTE"));
        Assert.Equal("d", Found("bagno"));
        Assert.Equal("a,d", Found("render"));
        Assert.Equal("b", Found("nuovo sito"));
        Assert.Equal("", Found("fantasma"));
        Assert.Equal("", Found(" "));
    }

    [Fact]
    public void By_number_of_the_last_list()
    {
        Assert.Equal("", Found("1"));
        _memory.Number([_chats.Find("d")!, _chats.Find("b")!]);
        Assert.Equal("d", Found("1"));
        Assert.Equal("b", Found("2"));
        Assert.Equal("b", Found("numero 2"));
        Assert.Equal("", Found("3"));
    }

    [Fact]
    public void The_one_on_the_phone()
    {
        Assert.Equal("", Found("aperta"));
        _memory.OpenChat = "b";
        Assert.Equal("b", Found("aperta"));
        Assert.Equal("b", Found("questa"));
    }

    [Fact]
    public void By_id() => Assert.Equal("c", Found("c"));

    [Fact]
    public void Knows_the_time_where_the_phone_is()
    {
        _memory.PhoneTime(new DateTimeOffset(2026, 12, 22, 18, 41, 0, TimeSpan.FromHours(9)));
        _time.Advance(TimeSpan.FromMinutes(5));
        Assert.Equal(new DateTimeOffset(2026, 12, 22, 18, 46, 0, TimeSpan.FromHours(9)), _memory.Now);
    }
}
