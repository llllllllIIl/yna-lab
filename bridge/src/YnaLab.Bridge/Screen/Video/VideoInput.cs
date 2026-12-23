using System.Text.Json;

namespace YnaLab.Bridge.Screen.Video;

/// <summary>The fingers of the phone on the mouse and the keyboard of the PC. Remembers what is pressed, to let it go at the end.</summary>
public sealed class VideoInput(IInputInjector input)
{
    private const int LongestText = 4000, MostErased = 500, MostKeys = 50, FarthestWheel = 12_000;
    private readonly Lock _lock = new();
    private readonly HashSet<MouseButton> _pressed = [];
    private bool _isOver;

    /// <summary>The one the phone sees now.</summary>
    public ScreenInfo? Monitor { get; set; }

    /// <exception cref="ArgumentException">An unknown key.</exception>
    public void Handle(JsonElement m)
    {
        lock (_lock)
        {
            if (_isOver || Monitor is not { } monitor) return;
            switch (m.GetProperty("type").GetString())
            {
                case "move":
                {
                    var (x, y) = ScreenMath.ToPixel(monitor, m.GetProperty("x").GetDouble(), m.GetProperty("y").GetDouble());
                    input.Move(x, y);
                    break;
                }
                case "button":
                {
                    var button = m.GetProperty("button").GetString() switch
                    {
                        "left" => MouseButton.Left,
                        "right" => MouseButton.Right,
                        "middle" => MouseButton.Middle,
                        _ => throw new FormatException("unknown button"),
                    };
                    var isDown = m.GetProperty("down").GetBoolean();
                    if (isDown ? _pressed.Add(button) : _pressed.Remove(button)) input.Button(button, isDown);
                    break;
                }
                case "wheel":
                    input.Wheel(Whole(m, "dx", FarthestWheel), Whole(m, "dy", FarthestWheel));
                    break;
                case "text":
                {
                    var erase = Math.Max(0, Whole(m, "erase", MostErased));
                    if (erase > 0) input.Key("backspace", erase);
                    // As it is, except that a new line would send a message or start a command.
                    var text = m.TryGetProperty("text", out var t) ? t.GetString()?.ReplaceLineEndings(" ") : null;
                    if (text is { Length: > 0 and <= LongestText }) input.Text(text);
                    break;
                }
                case "key":
                    input.Key(m.GetProperty("key").GetString() ?? "", m.TryGetProperty("count", out _) ? Math.Max(1, Whole(m, "count", MostKeys)) : 1);
                    break;
            }
        }
    }

    private static int Whole(JsonElement m, string name, int most) =>
        m.TryGetProperty(name, out var v) ? (int)Math.Clamp(Math.Round(v.GetDouble()), -most, most) : 0;

    /// <summary>The phone is gone: nothing stays pressed, and nothing more is accepted.</summary>
    public void LetGo()
    {
        lock (_lock)
        {
            _isOver = true;
            foreach (var button in _pressed) input.Button(button, false);
            _pressed.Clear();
        }
    }
}
