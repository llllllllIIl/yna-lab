using YnaLab.Bridge.Voice;

namespace YnaLab.Bridge.Tests.Voice;

public class SpokenItalianTests
{
    [Theory]
    [InlineData("Sono le 9:41.", "Sono le nove e quarantuno.")]
    [InlineData("Alle 10:30 hai il dentista, alle 14:05 la riunione.", "Alle dieci e mezza hai il dentista, alle quattordici e cinque la riunione.")]
    [InlineData("Finisce all'1:00, non alle 00:15.", "Finisce all'una, non alle mezzanotte e quindici.")]
    [InlineData("Il rendering è al 62%.", "Il rendering è al sessantadue per cento.")]
    [InlineData("L'8% e l'1% della memoria.", "L'otto per cento e l'uno per cento della memoria.")]
    [InlineData("Occupa 4,8 GB su 16 GB, 1 GB è libero.", "Occupa quattro virgola otto giga su sedici giga, un giga è libero.")]
    [InlineData("Mancano 14 min e 1 h.", "Mancano quattordici minuti e un'ora.")]
    [InlineData("Costa 12,50 € oppure €1.250.", "Costa dodici virgola cinquanta euro oppure milleduecentocinquanta euro.")]
    [InlineData("Il 23/12/2026 alle 8.", "Il ventitré dicembre duemilaventisei alle otto.")]
    [InlineData("Dal 1 maggio al 1° giugno.", "Dal primo maggio al primo giugno.")]
    [InlineData("Ho trovato 1 foto, 1 chat, 1 programma, 1 studente e 1 email.", "Ho trovato una foto, una chat, un programma, uno studente e un'email.")]
    [InlineData("Ci sono 21 file e 183 foto.", "Ci sono ventuno file e centottantatré foto.")]
    [InlineData("La versione 2.0.4 è pronta.", "La versione due punto zero punto quattro è pronta.")]
    [InlineData("Il codice è 0423.", "Il codice è zero quattro due tre.")]
    [InlineData("La GPU del PC è a 71°C, fuori ci sono -3°.", "La gi pi u del pi ci è a settantuno gradi, fuori ci sono meno tre gradi.")]
    [InlineData("Una RTX 4090 e un MP3 in 3D.", "Una RTX quattromilanovanta e un MP tre in tre D.")]
    [InlineData("Ho chiuso Discord, Steam ed Edge.", "Ho chiuso Discord, Steam ed Edge.")]
    [InlineData("Restano 1.500.000 righe.", "Restano un milione e cinquecentomila righe.")]
    [InlineData("Da 2 a 3 volte, tra 5 s.", "Da due a tre volte, tra cinque secondi.")]
    public void Numbers_are_written_as_they_are_said(string text, string said) => Assert.Equal(said, SpokenItalian.Write(text));

    [Theory]
    [InlineData(0, "zero")]
    [InlineData(3, "tre")]
    [InlineData(13, "tredici")]
    [InlineData(28, "ventotto")]
    [InlineData(33, "trentatré")]
    [InlineData(100, "cento")]
    [InlineData(101, "centouno")]
    [InlineData(188, "centottantotto")]
    [InlineData(1000, "mille")]
    [InlineData(1920, "millenovecentoventi")]
    [InlineData(2026, "duemilaventisei")]
    [InlineData(113, "centotredici")]
    [InlineData(1_000_000, "un milione")]
    [InlineData(2_000_003, "due milioni e tre")]
    [InlineData(-5, "meno cinque")]
    public void Whole_numbers(long number, string said) => Assert.Equal(said, SpokenItalian.Number(number));

    [Fact]
    public void Nothing_that_can_be_written_breaks_it()
    {
        var random = new Random(7);
        const string pieces = "0123456789.,:/°%€$- GMBhsmin1aA'\n";
        for (var i = 0; i < 20_000; i++)
        {
            var text = string.Concat(Enumerable.Range(0, random.Next(1, 24)).Select(_ => pieces[random.Next(pieces.Length)]));
            Assert.NotNull(SpokenItalian.Write(text));
        }
    }
}
