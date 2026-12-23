using System.Text.Json;
using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Call;

/// <summary>What Claude does during a turn. Turn: the number that <see cref="CallSession.Say"/> gave.</summary>
internal abstract record CallEvent(int Turn);

internal sealed record TextPiece(int Turn, string Text) : CallEvent(Turn);

/// <summary>Claude finished a piece of text: what is left has to be said now.</summary>
internal sealed record TextEnded(int Turn) : CallEvent(Turn);

internal sealed record ToolStarted(int Turn, string Tool) : CallEvent(Turn);

internal sealed record ApprovalWanted(int Turn, string RequestId, string Tool, JsonElement Input) : CallEvent(Turn);

/// <summary>Claude does not need the answer any more.</summary>
internal sealed record ApprovalGone(int Turn, string RequestId) : CallEvent(Turn);

/// <summary>The link with Claude's servers is failing; Claude Code is trying again.</summary>
internal sealed record Slow(int Turn) : CallEvent(Turn);

/// <summary>Claude crashed before doing anything: the same sentence was sent again.</summary>
internal sealed record Restarted(int Turn) : CallEvent(Turn);

/// <summary>The conversation could not be continued: this Claude knows nothing of what was said before.</summary>
internal sealed record Forgot(int Turn) : CallEvent(Turn);

internal sealed record TurnEnded(int Turn, ClaudeFailure? Failure) : CallEvent(Turn);
