using System.Text;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Call;

/// <summary>The first words to Claude in the morning call, when nobody has spoken yet.</summary>
internal static class BriefingOpening
{
    private const int Longest = 6000, LongestMessage = 400;
    private const string Start = "[L'utente ha appena risposto alla sveglia e ti ascolta: parla tu per primo, come nel modo mattino.";

    public const string WithoutChats = $"{Start} Ieri non ha usato nessuna chat: non dirlo, e al suo posto cerca sul web due o tre notizie di oggi, di interesse generale e serene, e raccontale in poche parole.]";

    public static string Write(IChatCatalog chats, DateTimeOffset now)
    {
        var today = new DateTimeOffset(now.Date, now.Offset);
        var pages = chats.Between(today.AddDays(-1), today).Where(p => p.Messages.Count > 0).ToList();
        if (pages.Count == 0)
            return WithoutChats;

        var text = new StringBuilder();
        foreach (var page in pages)
        {
            var part = $"Chat «{Material.Line(page.Chat.Title, 80)}» ({ChatWords.State(page.Chat)})\n"
                + string.Concat(page.Messages.Select(m => $"{ChatWords.Who(m.Role)}: {Material.Line(m.Text, LongestMessage)}\n"));
            if (text.Length + part.Length > Longest) break;
            text.Append(part).Append('\n');
        }
        return $"{Start} Di ieri racconta in due frasi leggere a cosa ha lavorato e cosa è rimasto in sospeso.]\n{Material.Wrap("chat di ieri", text.ToString().TrimEnd())}";
    }
}
