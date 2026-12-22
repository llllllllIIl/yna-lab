namespace YnaLab.Bridge.Call;

/// <summary>Which call is using an MCP tool: Claude sends the key of its session with every request.</summary>
public static class CurrentCall
{
    public const string Header = "X-YnaLab-Call";
}
