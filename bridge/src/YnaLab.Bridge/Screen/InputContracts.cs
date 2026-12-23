namespace YnaLab.Bridge.Screen;

public enum MouseButton { Left, Right, Middle }

public interface IInputInjector
{
    (int X, int Y) CursorPosition();
    void Move(int x, int y);
    void Button(MouseButton b, bool down);
    void Click(int x, int y, MouseButton b, int count = 1);
    /// <summary>deltaY in wheel notches: negative scrolls down, as on a phone swipe up.</summary>
    void Scroll(int x, int y, int deltaY);
    /// <summary>Where the pointer is, in 1/120 of a notch: up and right are positive.</summary>
    void Wheel(int dx, int dy);
    void Text(string text);
    void Key(string combo, int count = 1);
}

/// <summary>Windows virtual-key codes the phone may send.</summary>
public enum VirtualKey : ushort
{
    Backspace = 0x08, Tab = 0x09, Enter = 0x0D, Shift = 0x10, Control = 0x11, Alt = 0x12, Escape = 0x1B,
    CapsLock = 0x14, Space = 0x20, PageUp = 0x21, PageDown = 0x22, End = 0x23, Home = 0x24,
    Left = 0x25, Up = 0x26, Right = 0x27, Down = 0x28, PrintScreen = 0x2C, Insert = 0x2D, Delete = 0x2E,
    D0 = 0x30, D1, D2, D3, D4, D5, D6, D7, D8, D9,
    A = 0x41, B, C, D, E, F, G, H, I, J, K, L, M, N, O, P, Q, R, S, T, U, V, W, X, Y, Z,
    Win = 0x5B, Menu = 0x5D,
    F1 = 0x70, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12,
    VolumeMute = 0xAD, VolumeDown, VolumeUp, NextTrack, PreviousTrack, PlayPause = 0xB3,
    Plus = 0xBB, Comma, Minus, Period,
}

public static class ScreenMath
{
    /// <summary>Phone coordinates 0..1 (clamped, NaN = centre) to physical pixels inside the screen.</summary>
    public static (int X, int Y) ToPixel(ScreenInfo s, double nx, double ny)
    {
        static double Clamp(double v) => double.IsNaN(v) ? 0.5 : Math.Clamp(v, 0, 1);
        return (s.X + (int)Math.Round(Clamp(nx) * (s.Width - 1)), s.Y + (int)Math.Round(Clamp(ny) * (s.Height - 1)));
    }

    /// <summary>Trackpad-style move: from the current cursor by (dx, dy), kept inside the chosen screen.</summary>
    public static (int X, int Y) MoveBy(ScreenInfo s, (int X, int Y) current, int dx, int dy) =>
        (Math.Clamp(current.X + dx, s.X, s.X + s.Width - 1), Math.Clamp(current.Y + dy, s.Y, s.Y + s.Height - 1));
}

public static class KeyParser
{
    private static readonly Dictionary<string, VirtualKey> Names = new(StringComparer.OrdinalIgnoreCase)
    {
        ["ctrl"] = VirtualKey.Control, ["control"] = VirtualKey.Control, ["alt"] = VirtualKey.Alt,
        ["shift"] = VirtualKey.Shift, ["win"] = VirtualKey.Win, ["enter"] = VirtualKey.Enter, ["return"] = VirtualKey.Enter,
        ["backspace"] = VirtualKey.Backspace, ["tab"] = VirtualKey.Tab, ["escape"] = VirtualKey.Escape, ["esc"] = VirtualKey.Escape,
        ["delete"] = VirtualKey.Delete, ["up"] = VirtualKey.Up, ["down"] = VirtualKey.Down, ["left"] = VirtualKey.Left,
        ["right"] = VirtualKey.Right, ["home"] = VirtualKey.Home, ["end"] = VirtualKey.End, ["pageup"] = VirtualKey.PageUp,
        ["pagedown"] = VirtualKey.PageDown, ["space"] = VirtualKey.Space,
        ["insert"] = VirtualKey.Insert, ["printscreen"] = VirtualKey.PrintScreen, ["menu"] = VirtualKey.Menu, ["capslock"] = VirtualKey.CapsLock,
        ["mute"] = VirtualKey.VolumeMute, ["volumedown"] = VirtualKey.VolumeDown, ["volumeup"] = VirtualKey.VolumeUp,
        ["next"] = VirtualKey.NextTrack, ["previous"] = VirtualKey.PreviousTrack, ["playpause"] = VirtualKey.PlayPause,
        // The sign "+" already joins the keys.
        ["plus"] = VirtualKey.Plus, ["minus"] = VirtualKey.Minus, ["comma"] = VirtualKey.Comma, ["period"] = VirtualKey.Period,
    };

    /// <summary>"ctrl+c", "alt+tab", "f12", "win+d": modifiers first, then the key, pressed in that order.</summary>
    public static IReadOnlyList<VirtualKey> Parse(string combo)
    {
        var parts = combo.Split('+', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (parts.Length == 0) throw new ArgumentException("tasto vuoto", nameof(combo));
        return parts.Select(One).ToList();
    }

    private static VirtualKey One(string name)
    {
        if (Names.TryGetValue(name, out var k)) return k;
        if (name.Length == 1 && char.IsAsciiLetter(name[0])) return (VirtualKey)((ushort)VirtualKey.A + (char.ToUpperInvariant(name[0]) - 'A'));
        if (name.Length == 1 && char.IsAsciiDigit(name[0])) return (VirtualKey)((ushort)VirtualKey.D0 + (name[0] - '0'));
        if (name.Length is 2 or 3 && (name[0] is 'f' or 'F') && int.TryParse(name[1..], out var n) && n is >= 1 and <= 12)
            return (VirtualKey)((ushort)VirtualKey.F1 + (n - 1));
        throw new ArgumentException($"tasto sconosciuto: {name}", nameof(name));
    }
}
