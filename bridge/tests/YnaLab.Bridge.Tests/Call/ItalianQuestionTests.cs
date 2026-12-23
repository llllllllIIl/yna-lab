using YnaLab.Bridge.Call;

namespace YnaLab.Bridge.Tests.Call;

public class ItalianQuestionTests
{
    [Theory]
    [InlineData("Chiudo Blender?")]
    [InlineData("Creo la cartella prova1?")]
    [InlineData("Apro il video di ieri sera?")]
    [InlineData("Posso spostare le foto nella cartella Vacanze?")]
    [InlineData("  Metto il volume a metà? ")]
    [InlineData("Vuoi che cerchi i file più grandi?")]
    public void Good_questions(string text) => Assert.True(ItalianQuestion.IsUsable(text));

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("?")]
    [InlineData("Create folder prova1")]
    [InlineData("Create the folder?")]
    [InlineData("Close Blender?")]
    [InlineData("Undo last change?")]
    [InlineData("Creo la cartella prova1")]
    [InlineData("Creo C:\\Users\\prova?")]
    [InlineData("Eseguo `Remove-Item`?")]
    [InlineData("Apro https://example.com?")]
    [InlineData("Eseguo Stop-Process -Name blender?")]
    [InlineData("Apro il file $nome?")]
    [InlineData("Prima riga?\nSeconda riga?")]
    [InlineData("Faccio una cosa molto lunga da spiegare che continua e continua e continua senza mai arrivare al punto, perché chi l'ha scritta non ha pensato che qualcuno la dovesse ascoltare al telefono?")]
    public void Not_good_to_be_read_aloud(string? text) => Assert.False(ItalianQuestion.IsUsable(text));
}
