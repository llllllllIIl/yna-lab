using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Tests;

public class PromptBuilderTests
{
    [Fact]
    public void Prompt_includes_agenda_context()
    {
        var p = PromptBuilder.Build("Pianifica", [new AgendaItem("08:30", "09:00", "Briefing", false, true)]);
        Assert.Equal("Contesto: agenda di oggi dell'utente\n- 08:30–09:00 Briefing [fatto]\n\nRichiesta: Pianifica", p);
    }

    [Fact]
    public void Priority_items_are_marked()
    {
        var p = PromptBuilder.Build("x", [new AgendaItem("10:00", "11:30", "Call", true, false)]);
        Assert.Contains("- 10:00–11:30 Call [priorità]\n", p);
    }

    [Fact]
    public void Without_agenda_prompt_is_the_text()
    {
        Assert.Equal("Spegni il PC", PromptBuilder.Build("Spegni il PC", null));
        Assert.Equal("Spegni il PC", PromptBuilder.Build("Spegni il PC", []));
    }
}
