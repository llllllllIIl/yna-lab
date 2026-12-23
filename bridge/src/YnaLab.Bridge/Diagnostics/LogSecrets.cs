using System.Text.RegularExpressions;

namespace YnaLab.Bridge.Diagnostics;

/// <summary>Takes tokens and pairing codes out of a text. WebSocket addresses carry the token, and errors like to quote addresses.</summary>
public static partial class LogSecrets
{
    public static string Hide(string text) => Secret().Replace(text, "$1***");

    [GeneratedRegex("""((?:\b(?:token|code)=)|(?:\bBearer\s+)|(?:"(?:token|code|X-YnaLab-Mcp)"\s*:\s*"))[^\s"'&]+""",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex Secret();
}
