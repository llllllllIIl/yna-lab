using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Screen;

/// <summary>Mouse and keyboard through SendInput, in physical pixels of the virtual desktop.</summary>
public sealed partial class WindowsInputInjector : IInputInjector
{
    private const uint InputMouse = 0, InputKeyboard = 1;
    private const uint MouseMove = 0x0001, LeftDown = 0x0002, LeftUp = 0x0004, RightDown = 0x0008, RightUp = 0x0010,
        MiddleDown = 0x0020, MiddleUp = 0x0040, WheelTurn = 0x0800, SideWheelTurn = 0x1000, VirtualDesk = 0x4000, Absolute = 0x8000;
    private const uint Extended = 0x0001, KeyUp = 0x0002, Unicode = 0x0004;
    private const int WheelDelta = 120;

    /// <summary>
    /// The keys with the E0 prefix on a real keyboard. Windows does not say it for the arrows and their neighbours:
    /// without it they are those of the number pad, and Shift with an arrow selects nothing.
    /// </summary>
    private static readonly HashSet<ushort> ExtendedKeys =
    [
        0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x2C, 0x2D, 0x2E, // page up, page down, end, home, arrows, print, insert, delete
        0x5B, 0x5C, 0x5D, 0x6F, 0xA3, 0xA5,                               // Windows, menu, divide, right Ctrl, right Alt
        0xAD, 0xAE, 0xAF, 0xB0, 0xB1, 0xB2, 0xB3,                         // volume and music
    ];

    public (int X, int Y) CursorPosition() => GetCursorPos(out var p) ? (p.X, p.Y) : (0, 0);

    public void Move(int x, int y)
    {
        var (ax, ay) = ToAbsolute(x, y);
        Send(MouseInput(ax, ay, 0, MouseMove | Absolute | VirtualDesk));
    }

    public void Button(MouseButton b, bool down) => Send(MouseInput(0, 0, 0, Flag(b, down)));

    public void Click(int x, int y, MouseButton b, int count = 1)
    {
        Move(x, y);
        for (var i = 0; i < Math.Clamp(count, 1, 3); i++)
            Send(MouseInput(0, 0, 0, Flag(b, true)), MouseInput(0, 0, 0, Flag(b, false)));
    }

    public void Scroll(int x, int y, int deltaY)
    {
        Move(x, y);
        Send(MouseInput(0, 0, deltaY * WheelDelta, WheelTurn));
    }

    public void Wheel(int dx, int dy)
    {
        if (dy != 0) Send(MouseInput(0, 0, dy, WheelTurn));
        if (dx != 0) Send(MouseInput(0, 0, dx, SideWheelTurn));
    }

    public void Text(string text)
    {
        var inputs = new List<Input>();
        foreach (var ch in text.ReplaceLineEndings("\r"))
        {
            inputs.Add(KeyInput(0, ch, Unicode));
            inputs.Add(KeyInput(0, ch, Unicode | KeyUp));
        }
        if (inputs.Count > 0) Send([.. inputs]);
    }

    public void Key(string combo, int count = 1)
    {
        var keys = KeyParser.Parse(combo);
        Input[] once = [.. keys.Select(k => KeyInput((ushort)k, false)), .. keys.Reverse().Select(k => KeyInput((ushort)k, true))];
        for (var i = 0; i < count; i++) Send(once);
    }

    private static uint Flag(MouseButton b, bool down) => b switch
    {
        MouseButton.Right => down ? RightDown : RightUp,
        MouseButton.Middle => down ? MiddleDown : MiddleUp,
        _ => down ? LeftDown : LeftUp,
    };

    /// <summary>Absolute mouse coordinates are 0..65535 across the whole virtual desktop.</summary>
    private static (int X, int Y) ToAbsolute(int x, int y)
    {
        int left = GetSystemMetrics(76), top = GetSystemMetrics(77), width = GetSystemMetrics(78), height = GetSystemMetrics(79);
        return (Absolute16(x - left, width), Absolute16(y - top, height));
    }

    /// <summary>The smallest value that falls on this pixel, both when Windows truncates and when it rounds.</summary>
    internal static int Absolute16(int pixel, int size)
    {
        size = Math.Max(1, size);
        return (int)(((long)Math.Clamp(pixel, 0, size - 1) * 65536 + size - 1) / size);
    }

    /// <summary>The place of a key on the keyboard: games and remote desktops read that, not its meaning.</summary>
    internal static (ushort Scan, uint Flags) Physical(ushort key) =>
        ((ushort)(key == (ushort)VirtualKey.PrintScreen ? 0x37 : MapVirtualKeyW(key, 0) & 0xFF), ExtendedKeys.Contains(key) ? Extended : 0);

    private static Input KeyInput(ushort key, bool isUp)
    {
        var (scan, flags) = Physical(key);
        return KeyInput(key, (char)scan, flags | (isUp ? KeyUp : 0));
    }

    private static Input MouseInput(int dx, int dy, int data, uint flags) =>
        new() { Type = InputMouse, U = new InputUnion { Mouse = new MouseInputData { Dx = dx, Dy = dy, MouseData = data, Flags = flags } } };

    private static Input KeyInput(ushort vk, char scan, uint flags) =>
        new() { Type = InputKeyboard, U = new InputUnion { Keyboard = new KeyboardInputData { Vk = vk, Scan = scan, Flags = flags } } };

    private static void Send(params Input[] inputs) => SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<Input>());

    [StructLayout(LayoutKind.Sequential)]
    private struct Input { public uint Type; public InputUnion U; }

    [StructLayout(LayoutKind.Explicit)]
    private struct InputUnion
    {
        [FieldOffset(0)] public MouseInputData Mouse;
        [FieldOffset(0)] public KeyboardInputData Keyboard;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MouseInputData { public int Dx, Dy, MouseData; public uint Flags, Time; public nint ExtraInfo; }

    [StructLayout(LayoutKind.Sequential)]
    // All members blittable: a char here made .NET marshal the union field by field and wipe the mouse data.
    private struct KeyboardInputData { public ushort Vk; public ushort Scan; public uint Flags, Time; public nint ExtraInfo; }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint SendInput(uint count, Input[] inputs, int size);

    [LibraryImport("user32.dll")]
    private static partial int GetSystemMetrics(int index);

    [LibraryImport("user32.dll")]
    private static partial uint MapVirtualKeyW(uint code, uint type);

    [StructLayout(LayoutKind.Sequential)]
    private struct Point { public int X, Y; }

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetCursorPos(out Point point);
}
