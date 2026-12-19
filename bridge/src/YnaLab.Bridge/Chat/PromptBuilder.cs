using System.Text;

namespace YnaLab.Bridge.Chat;

public static class PromptBuilder
{
    public static string Build(string text, IReadOnlyList<AgendaItem>? agenda)
    {
        if (agenda is null || agenda.Count == 0) return text;

        var sb = new StringBuilder("Contesto: agenda di oggi dell'utente\n");
        foreach (var item in agenda)
        {
            sb.Append("- ").Append(item.Start).Append('–').Append(item.End).Append(' ').Append(item.Title);
            if (item.Priority) sb.Append(" [priorità]");
            if (item.Done) sb.Append(" [fatto]");
            sb.Append('\n');
        }
        sb.Append("\nRichiesta: ").Append(text);
        return sb.ToString();
    }
}
