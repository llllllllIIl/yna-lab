using System.Text.RegularExpressions;

namespace YnaLab.Bridge.Chats;

/// <summary>How an answer can reach a chat, best way first (docs/api.md, "Ways to reply").</summary>
internal static partial class ReplyWays
{
    public const string Auto = "auto", Resume = "resume", Note = "note", Copy = "copy", Screen = "screen";

    public static bool IsKnown(string via) => via is Auto or Resume or Note or Copy or Screen;

    public static IReadOnlyList<string> Of(ChatState state, LiveSession? live)
    {
        if (live is null) return [Resume, Copy];
        List<string> ways = [];
        if (HasInbox(live)) ways.Add(Note);
        ways.Add(Copy);
        if (live.DesktopId is null) return ways;
        // A permission or a question is answered only where it is asked: a note would wait behind it.
        if (state is ChatState.NeedsApproval or ChatState.Asks) ways.Insert(0, Screen);
        else ways.Add(Screen);
        return ways;
    }

    /// <summary>The address ends in the instructions for a helper, so its form is checked.</summary>
    private static bool HasInbox(LiveSession live) => live.InboxPath is not null && InboxForm().IsMatch(live.InboxPath);

    [GeneratedRegex(@"\A\\\\\.\\pipe\\[\w\\.-]{1,200}\z")]
    private static partial Regex InboxForm();
}
