using System.Threading.Channels;

namespace YnaLab.Bridge.Call;

/// <param name="SessionId">The conversation.</param>
/// <param name="Resume">Continue it; otherwise it is born now.</param>
/// <param name="Model">smart or fast.</param>
/// <param name="Key">Tells the bridge which call the tools are used by.</param>
internal sealed record ClaudeStart(string SessionId, bool Resume, string Model, string Key);

internal interface IClaudeLauncher
{
    /// <exception cref="Chat.ClaudeMissingException">Claude Code is not on this PC.</exception>
    IClaudeProcess Start(ClaudeStart start);
}

/// <summary>One claude that speaks JSON lines.</summary>
internal interface IClaudeProcess
{
    /// <summary>What it writes; ends when it exits.</summary>
    ChannelReader<string> Lines { get; }

    /// <summary>The last lines of its error output, for the log.</summary>
    IReadOnlyList<string> LastErrors { get; }

    /// <summary>Never blocks. Does nothing if it is gone.</summary>
    void Write(string line);

    /// <summary>Lets it finish by itself, for a few seconds at most.</summary>
    Task CloseAsync();

    /// <summary>Ends it now, with the commands it was running but not the programs it opened for the user.</summary>
    void Kill();
}
