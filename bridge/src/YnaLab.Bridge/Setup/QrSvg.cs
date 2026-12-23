using System.Net;
using System.Text;
using QRCoder;

namespace YnaLab.Bridge.Setup;

/// <summary>A QR code as one SVG path, one unit per module, with the quiet zone that cameras need around it.</summary>
public static class QrSvg
{
    public static string Draw(string text, string label)
    {
        using var generator = new QRCodeGenerator();
        using var code = generator.CreateQrCode(text, QRCodeGenerator.ECCLevel.M);
        var rows = code.ModuleMatrix; // the quiet zone of four modules is already in it
        var path = new StringBuilder();
        for (var y = 0; y < rows.Count; y++)
        {
            for (var x = 0; x < rows[y].Count; x++)
            {
                if (!rows[y][x]) continue;
                var start = x;
                while (x < rows[y].Count && rows[y][x]) x++;
                path.Append($"M{start} {y}h{x - start}v1h-{x - start}z");
            }
        }
        return $"""<svg viewBox="0 0 {rows.Count} {rows.Count}" role="img" aria-label="{WebUtility.HtmlEncode(label)}" shape-rendering="crispEdges"><path fill="#03060D" d="{path}"/></svg>""";
    }
}
