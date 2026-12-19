using System.Text;
using YnaLab.Bridge.History;

namespace YnaLab.Bridge.Chat;

/// <summary>What Claude gets when the user answers the morning alarm: yesterday's Claude chats, briefly.</summary>
public static class BriefingContext
{
    public const int MaxChars = 6000;
    private const int LinesPerChat = 4;
    private const int LineChars = 240;

    public static string Build(IEnumerable<SessionDetail> sessions, DateTimeOffset now)
    {
        var today = now.Date;
        var yesterday = today.AddDays(-1);
        var chats = sessions
            .Where(s => s.Summary.UpdatedAt.ToOffset(now.Offset).Date == yesterday)
            .OrderBy(s => s.Summary.UpdatedAt)
            .ToList();
        if (chats.Count == 0) return "Ieri non ci sono state chat con Claude.";

        var sb = new StringBuilder("Chat di ieri con Claude:\n");
        foreach (var chat in chats)
        {
            var block = new StringBuilder($"- {chat.Summary.Title}\n");
            foreach (var line in chat.Messages.TakeLast(LinesPerChat))
            {
                var text = line.Text.ReplaceLineEndings(" ");
                if (text.Length > LineChars) text = text[..LineChars] + "…";
                block.Append("  ").Append(line.Role == "user" ? "Utente" : "Claude").Append(": ").Append(text).Append('\n');
            }
            if (sb.Length + block.Length > MaxChars) break;
            sb.Append(block);
        }
        return sb.ToString().TrimEnd();
    }
}
