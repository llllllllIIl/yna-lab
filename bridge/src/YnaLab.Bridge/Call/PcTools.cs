using System.ComponentModel;
using ModelContextProtocol.Protocol;
using ModelContextProtocol.Server;

namespace YnaLab.Bridge.Call;

/// <summary>What is open on the PC, without taking a picture of the screen.</summary>
[McpServerToolType]
internal sealed class PcTools(IOpenWindows windows, CurrentCall current)
{
    [McpServerTool(Name = "pc_windows", ReadOnly = true), Description("Le finestre aperte sul PC: programma e titolo.")]
    public CallToolResult List()
    {
        if (current.Find() is null) return Reply.NoCall;
        var open = windows.List();
        return Reply.Text(open.Count == 0
            ? "Nessuna finestra aperta."
            : Material.Wrap("finestre aperte", string.Join('\n', open.Select(w => $"{Material.Line(w.Program, 60)}: {Material.Line(w.Title, 120)}{(w.Front ? " (in primo piano)" : "")}"))));
    }
}
