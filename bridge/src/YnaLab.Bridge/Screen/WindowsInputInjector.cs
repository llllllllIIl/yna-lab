using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Screen;

/// <summary>Mouse and keyboard through SendInput, in physical pixels of the virtual desktop.</summary>
public sealed partial class WindowsInputInjector : IInputInjector
{
    private const uint InputMouse = 0, InputKeyboard = 1;
    private const uint MouseMove = 0x0001, LeftDown = 0x0002, LeftUp = 0x0004, RightDown = 0x0008, RightUp = 0x0010,
        MiddleDown = 0x0020, MiddleUp = 0x0040, Wheel = 0x0800, VirtualDesk = 0x4000, Absolute = 0x8000;
    private const uint KeyUp = 0x0002, Unicode = 0x0004;
    private const int WheelDelta = 120;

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
        Send(MouseInput(0, 0, deltaY * WheelDelta, Wheel));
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

    public void Key(string combo)
    {
        var keys = KeyParser.Parse(combo);
        var inputs = keys.Select(k => KeyInput((ushort)k, '\0', 0))
            .Concat(keys.Reverse().Select(k => KeyInput((ushort)k, '\0', KeyUp)))
            .ToArray();
        Send(inputs);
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
        return ((int)Math.Round((x - left) * 65535.0 / Math.Max(1, width - 1)),
                (int)Math.Round((y - top) * 65535.0 / Math.Max(1, height - 1)));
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

    [StructLayout(LayoutKind.Sequential)]
    private struct Point { public int X, Y; }

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetCursorPos(out Point point);
}
