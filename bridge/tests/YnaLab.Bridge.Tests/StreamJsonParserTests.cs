using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Tests;

public class StreamJsonParserTests
{
    [Fact]
    public void Parses_init_text_tooluse_result()
    {
        Assert.Equal(new SessionStarted("s1"),
            StreamJsonParser.ParseLine("""{"type":"system","subtype":"init","session_id":"s1"}""").Single());

        var evs = StreamJsonParser.ParseLine(
            """{"type":"assistant","message":{"content":[{"type":"text","text":"Ciao"},{"type":"tool_use","name":"Bash","input":{"command":"shutdown /s /t 300"}}]}}""").ToList();
        Assert.Equal(new AssistantText("Ciao"), evs[0]);
        Assert.Equal(new ToolUse("Bash", "shutdown /s /t 300"), evs[1]);

        Assert.Equal(new Finished("s1", false),
            StreamJsonParser.ParseLine("""{"type":"result","subtype":"success","is_error":false,"session_id":"s1"}""").Single());
    }

    [Theory]
    [InlineData("{not json")]
    [InlineData("")]
    [InlineData("""{"type":"user","message":{"content":[{"type":"tool_result","content":"x"}]}}""")]
    [InlineData("""{"type":"system","subtype":"hook"}""")]
    [InlineData("[1,2]")]
    public void Ignores_everything_else(string line) => Assert.Empty(StreamJsonParser.ParseLine(line));

    [Fact]
    public void Error_result_is_reported()
    {
        Assert.Equal(new Finished("s2", true),
            StreamJsonParser.ParseLine("""{"type":"result","subtype":"error_during_execution","is_error":true,"session_id":"s2"}""").Single());
    }

    [Fact]
    public void Tool_summary_uses_file_path_for_file_tools()
    {
        var ev = StreamJsonParser.ParseLine(
            """{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"C:\\a.txt","content":"x"}}]}}""").Single();
        Assert.Equal(new ToolUse("Write", @"C:\a.txt"), ev);
    }

    [Fact]
    public void Tool_summary_falls_back_to_tool_name()
    {
        var ev = StreamJsonParser.ParseLine(
            """{"type":"assistant","message":{"content":[{"type":"tool_use","name":"WebSearch","input":{"query":"x"}}]}}""").Single();
        Assert.Equal(new ToolUse("WebSearch", "WebSearch"), ev);
    }
}
