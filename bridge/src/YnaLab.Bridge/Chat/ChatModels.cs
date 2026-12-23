namespace YnaLab.Bridge.Chat;

public abstract record ChatEvent;
public sealed record SessionStarted(string SessionId) : ChatEvent;
public sealed record AssistantText(string Text) : ChatEvent;
public sealed record ToolUse(string Name, string Summary) : ChatEvent;
public sealed record Finished(string SessionId, bool IsError) : ChatEvent;

public sealed record AgendaItem(string Start, string End, string Title, bool Priority, bool Done);

/// <param name="InCopy">Goes on in a new session that begins like the one to resume, whose file is left alone.</param>
public sealed record ClaudeRun(string Prompt, string? ResumeSessionId, string WorkingDir, CallMode Mode = CallMode.None, int Screen = 0, bool InCopy = false);

public interface IClaudeRunner
{
    Task RunAsync(ClaudeRun run, Func<ChatEvent, Task> onEvent, CancellationToken ct);
}
