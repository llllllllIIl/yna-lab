using System.Collections.Concurrent;
using System.ComponentModel;
using ModelContextProtocol.Protocol;
using ModelContextProtocol.Server;
using YnaLab.Bridge.Screen;

namespace YnaLab.Bridge.Chat;

/// <summary>Size of the last screenshot Claude received per screen, so its pixel coordinates can be mapped back.</summary>
public sealed class ScreenshotScales
{
    private readonly ConcurrentDictionary<int, (ScreenInfo Screen, int Width, int Height)> _last = new();

    public void Remember(ScreenInfo screen, int width, int height) => _last[screen.Index] = (screen, width, height);

    public (int X, int Y)? ToScreen(int index, int x, int y)
    {
        if (!_last.TryGetValue(index, out var s)) return null;
        var sx = s.Screen.X + (int)Math.Round(Math.Clamp(x, 0, s.Width - 1) * (double)s.Screen.Width / s.Width);
        var sy = s.Screen.Y + (int)Math.Round(Math.Clamp(y, 0, s.Height - 1) * (double)s.Screen.Height / s.Height);
        return (sx, sy);
    }
}

/// <summary>Latest picture of the iPhone screen, sent by the app's screen-recording extension.</summary>
public sealed class PhoneFrameStore(TimeProvider time)
{
    private volatile Tuple<byte[], DateTimeOffset>? _latest;

    public (byte[] Jpeg, DateTimeOffset At)? Latest => _latest is { } l ? (l.Item1, l.Item2) : null;

    public void Put(byte[] jpeg, DateTimeOffset at) => _latest = Tuple.Create(jpeg, at);

    public TimeSpan? Age => _latest is { } l ? time.GetUtcNow() - l.Item2 : null;
}

/// <summary>What Claude can do during a call: look at the PC or the iPhone, and use the PC's mouse and keyboard.</summary>
[McpServerToolType]
public sealed class ComputerTools(IScreens screens, IInputInjector input, PhoneFrameStore phone, ScreenshotScales scales)
{
    public const int MaxWidth = 1280;
    private const string NoScreenshot = "Prima fai uno screenshot di questo schermo: le coordinate si riferiscono ai suoi pixel.";

    [McpServerTool(Name = "screenshot"), Description("Fotografa uno schermo del PC (0 = principale). Le coordinate per click e scroll sono nei pixel di questa immagine.")]
    public CallToolResult Screenshot(int screen = 0)
    {
        var info = screens.List().FirstOrDefault(s => s.Index == screen);
        if (info is null) return Text($"Schermo {screen} inesistente. Schermi: {string.Join(", ", screens.List().Select(s => s.Index))}.", error: true);

        var (w, h) = JpegEncoder.ScaledSize(info.Width, info.Height, MaxWidth);
        var jpeg = JpegEncoder.Encode(screens.Capture(screen), 70, MaxWidth);
        scales.Remember(info, w, h);
        return new CallToolResult
        {
            Content =
            [
                ImageContentBlock.FromBytes(jpeg, "image/jpeg"),
                new TextContentBlock
                {
                    Text = $"Schermo {screen}: {w}×{h} px (coordinate in questi pixel). Schermi disponibili: {string.Join(", ", screens.List().Select(s => s.Index))}.",
                },
            ],
        };
    }

    [McpServerTool(Name = "click"), Description("Clic sul PC nei pixel dell'ultimo screenshot dello schermo. button: left, right, middle; count: 1 o 2.")]
    public string Click(int x, int y, string button = "left", int count = 1, int screen = 0)
    {
        if (scales.ToScreen(screen, x, y) is not { } p) return NoScreenshot;
        var b = button.ToLowerInvariant() switch { "right" => MouseButton.Right, "middle" => MouseButton.Middle, _ => MouseButton.Left };
        input.Click(p.X, p.Y, b, Math.Clamp(count, 1, 3));
        return $"Clic {button} a {x},{y}.";
    }

    [McpServerTool(Name = "scroll"), Description("Scorre la rotella nel punto indicato (pixel dell'ultimo screenshot). amount negativo = giù.")]
    public string Scroll(int x, int y, int amount, int screen = 0)
    {
        if (scales.ToScreen(screen, x, y) is not { } p) return NoScreenshot;
        input.Scroll(p.X, p.Y, Math.Clamp(amount, -50, 50));
        return $"Scorrimento di {amount}.";
    }

    [McpServerTool(Name = "type_text"), Description("Scrive il testo dove si trova il cursore sul PC.")]
    public string TypeText(string text)
    {
        input.Text(text);
        return "Testo scritto.";
    }

    [McpServerTool(Name = "key"), Description("Preme un tasto o una combinazione sul PC, per esempio enter, ctrl+c, alt+tab, win+d, f5.")]
    public string Key(string combo)
    {
        try
        {
            input.Key(combo);
            return $"Premuto {combo}.";
        }
        catch (ArgumentException ex)
        {
            return ex.Message;
        }
    }

    [McpServerTool(Name = "phone_screenshot"), Description("Mostra l'ultima immagine dello schermo dell'iPhone dell'utente.")]
    public CallToolResult PhoneScreenshot()
    {
        if (phone.Latest is not { } latest)
            return Text("Nessuna immagine dall'iPhone: chiedi all'utente di avviare la registrazione schermo.");
        var age = (int)(phone.Age ?? TimeSpan.Zero).TotalSeconds;
        return new CallToolResult
        {
            Content =
            [
                ImageContentBlock.FromBytes(latest.Jpeg, "image/jpeg"),
                new TextContentBlock { Text = $"Schermo dell'iPhone di {age} secondi fa." },
            ],
        };
    }

    private static CallToolResult Text(string text, bool error = false) =>
        new() { Content = [new TextContentBlock { Text = text }], IsError = error };
}
