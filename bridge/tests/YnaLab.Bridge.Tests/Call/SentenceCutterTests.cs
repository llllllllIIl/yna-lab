using YnaLab.Bridge.Call;

namespace YnaLab.Bridge.Tests.Call;

public class SentenceCutterTests
{
    /// <summary>Feeds the text in pieces of the given size, as it arrives from Claude, then ends the block.</summary>
    private static List<string> Cut(string text, int chunk = 1)
    {
        var cutter = new SentenceCutter();
        var pieces = new List<string>();
        for (var i = 0; i < text.Length; i += chunk) pieces.AddRange(cutter.Add(text.Substring(i, Math.Min(chunk, text.Length - i))));
        pieces.AddRange(cutter.Flush());
        return pieces;
    }

    [Theory]
    [InlineData("Rendering ha finito tre versioni. Aspetta che tu scelga.", "Rendering ha finito tre versioni.|Aspetta che tu scelga.")]
    [InlineData("Vuoi che guardi? Ci metto poco!", "Vuoi che guardi?|Ci metto poco!")]
    [InlineData("Il file pesa 3.5 giga e basta. Lo sposto?", "Il file pesa 3.5 giga e basta.|Lo sposto?")]
    [InlineData("Ci vediamo alle 10.30 in centro. Va bene?", "Ci vediamo alle 10.30 in centro.|Va bene?")]
    [InlineData("Sono le 15. Hai tempo fino a sera.", "Sono le 15. Hai tempo fino a sera.")]
    [InlineData("Hai un appuntamento alle 15. Vuoi spostarlo?", "Hai un appuntamento alle 15.|Vuoi spostarlo?")]
    [InlineData("Ti ha scritto il sig. Rossi ieri sera. Rispondo?", "Ti ha scritto il sig. Rossi ieri sera.|Rispondo?")]
    [InlineData("Senti il dott. Bianchi, l'ing. Verdi e la prof.ssa Neri. Poi dimmi.", "Senti il dott. Bianchi, l'ing. Verdi e la prof.ssa Neri.|Poi dimmi.")]
    [InlineData("Ho letto di J. R. R. Tolkien stamattina. Bello.", "Ho letto di J. R. R. Tolkien stamattina.|Bello.")]
    [InlineData("Lavora per la Rossi S.p.A. di Milano da anni. Ti serve altro?", "Lavora per la Rossi S.p.A. di Milano da anni.|Ti serve altro?")]
    [InlineData("Dunque... vediamo cosa dice la chat. Ecco.", "Dunque... vediamo cosa dice la chat.|Ecco.")]
    [InlineData("Dunque… Vediamo cosa dice la chat. Ecco qui.", "Dunque… Vediamo cosa dice la chat.|Ecco qui.")]
    [InlineData("Ci sono mele, pere, ecc. Le compro domani?", "Ci sono mele, pere, ecc.|Le compro domani?")]
    [InlineData("Ci sono mele, ecc. nel frigo di casa. Le compro?", "Ci sono mele, ecc. nel frigo di casa.|Le compro?")]
    [InlineData("Per es. il video di ieri era pronto. Lo apro?", "Per es. il video di ieri era pronto.|Lo apro?")]
    [InlineData("Non so ancora cos'è. Guardo meglio.", "Non so ancora cos'è.|Guardo meglio.")]
    [InlineData("Ha detto: «Tutto pronto.» Poi ha chiuso.", "Ha detto: «Tutto pronto.»|Poi ha chiuso.")]
    [InlineData("Davvero?! Non ci credo proprio.", "Davvero?! Non ci credo proprio.")]
    public void Cuts_only_where_a_sentence_ends(string text, string expected)
    {
        Assert.Equal(expected.Split('|'), Cut(text));
        Assert.Equal(expected.Split('|'), Cut(text, 7));
        Assert.Equal(expected.Split('|'), Cut(text, 1000));
    }

    [Fact]
    public void A_sentence_is_ready_as_soon_as_the_next_one_begins()
    {
        var cutter = new SentenceCutter();
        Assert.Empty(cutter.Add("Rendering ha finito"));
        Assert.Empty(cutter.Add(" tre versioni."));
        Assert.Equal(["Rendering ha finito tre versioni."], cutter.Add(" As"));
    }

    [Fact]
    public void A_question_does_not_wait_for_the_next_word()
    {
        var cutter = new SentenceCutter();
        Assert.Equal(["Guardo la chat Rendering?"], cutter.Add("Guardo la chat Rendering? "));
    }

    [Fact]
    public void A_very_short_start_waits_for_company_but_not_past_the_end_of_the_block()
    {
        Assert.Equal(["Sì. Guardo Rendering."], Cut("Sì. Guardo Rendering."));
        Assert.Equal(["Ok."], Cut("Ok."));
    }

    [Fact]
    public void Long_sentences_are_cut_at_softer_marks()
    {
        var pieces = Cut("Ho guardato la chat del rendering e ho trovato una cosa: la cucina è pronta in tre versioni diverse con la luce della sera; "
                         + "il bagno invece è ancora in lavorazione e manca la parte della doccia.");
        Assert.Equal(3, pieces.Count);
        Assert.EndsWith("una cosa:", pieces[0]);
        Assert.EndsWith("della sera;", pieces[1]);
    }

    [Fact]
    public void Text_without_marks_never_waits_for_ever()
    {
        var pieces = Cut(string.Join(' ', Enumerable.Repeat("parola", 120)));
        Assert.True(pieces.Count >= 3);
        Assert.All(pieces, p => Assert.InRange(p.Length, 1, 240));
        Assert.Equal(120, pieces.Sum(p => p.Split(' ').Length));
    }

    [Fact]
    public void Lists_become_separate_pieces_without_marks()
    {
        Assert.Equal(["Ecco cosa c'è", "Rendering ha finito", "Sito sta lavorando"],
            Cut("**Ecco cosa c'è**\n\n- Rendering ha finito\n- Sito sta lavorando\n"));
        Assert.Equal(["Apri le impostazioni", "Tocca Batteria"], Cut("1. Apri le impostazioni\n2. Tocca Batteria"));
    }

    [Fact]
    public void Code_blocks_are_never_spoken()
    {
        Assert.Equal(["Ho fatto così, guarda.", "Ora funziona tutto."],
            Cut("Ho fatto così, guarda.\n```powershell\nRemove-Item C:\\x. Poi basta.\n```\nOra funziona tutto."));
        Assert.Equal(["Ecco il comando."], Cut("Ecco il comando.\n```\nshutdown /s"));
    }

    [Theory]
    [InlineData("")]
    [InlineData(" \n \n")]
    [InlineData("-")]
    [InlineData("👍")]
    [InlineData("a")]
    [InlineData("***\n---\n")]
    public void Nothing_to_say_gives_nothing(string text) => Assert.Empty(Cut(text));

    [Fact]
    public void Reset_forgets_what_was_waiting()
    {
        var cutter = new SentenceCutter();
        cutter.Add("Questa frase non");
        cutter.Reset();
        Assert.Empty(cutter.Flush());
        Assert.Equal(["Nuova frase detta bene."], cutter.Add("Nuova frase detta bene. E"));
    }
}

public class SpokenTextTests
{
    [Theory]
    [InlineData("Apri **Blender** adesso", "Apri Blender adesso")]
    [InlineData("Apri `Blender` adesso", "Apri Blender adesso")]
    [InlineData("Usa `Get-Process | Stop-Process` se vuoi", "Usa se vuoi")]
    [InlineData("Vedi [la guida](https://example.com/a?b=c).", "Vedi la guida.")]
    [InlineData("È su https://example.com/pagina.", "È su.")]
    [InlineData("## Risultati di oggi", "Risultati di oggi")]
    [InlineData("Fatto ✅ tutto a posto 👨‍👩‍👧 🇮🇹", "Fatto tutto a posto")]
    [InlineData("Fuori ci sono 12° e costa 5 € più il 10%", "Fuori ci sono 12° e costa 5 € più il 10%")]
    [InlineData("Il lavoro — quello di ieri — è pronto", "Il lavoro, quello di ieri, è pronto")]
    [InlineData("Da qui → a lì", "Da qui, a lì")]
    [InlineData("È in C:\\Users\\nome\\Video\\finale.mp4 da ieri", "È in finale.mp4 da ieri")]
    [InlineData("Programmo in C# e scrivo nome_file", "Programmo in C# e scrivo nome file")]
    [InlineData("<b>Ciao</b> a tutti", "Ciao a tutti")]
    [InlineData("L'ho fatto: «va bene», ha detto", "L'ho fatto: «va bene», ha detto")]
    [InlineData("🎉", "")]
    [InlineData("è", "")]
    public void Leaves_only_what_can_be_said(string text, string expected) => Assert.Equal(expected, SpokenText.Clean(text));
}
