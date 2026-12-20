using System.Reflection;
using System.Runtime.InteropServices;
using YnaLab.Bridge.Screen;

namespace YnaLab.Bridge.Tests;

public class InputStructTests
{
    /// <summary>
    /// SendInput's INPUT is a union of mouse and keyboard data. When .NET marshals it field by field
    /// (non-blittable members), the keyboard member is copied after the mouse one and wipes it:
    /// the mouse never moves. The bytes Windows receives must still hold the mouse movement.
    /// </summary>
    [Fact]
    public void Marshaled_mouse_input_keeps_its_coordinates()
    {
        var injector = typeof(WindowsInputInjector);
        var build = injector.GetMethod("MouseInput", BindingFlags.NonPublic | BindingFlags.Static)!;
        var input = build.Invoke(null, [123, 456, 0, 0x8001u])!;
        var size = Marshal.SizeOf(input.GetType());
        var buffer = Marshal.AllocHGlobal(size);
        try
        {
            Marshal.StructureToPtr(input, buffer, false);
            Assert.Equal(40, size);
            Assert.Equal(123, Marshal.ReadInt32(buffer, 8));   // dx
            Assert.Equal(456, Marshal.ReadInt32(buffer, 12));  // dy
            Assert.Equal(0x8001, Marshal.ReadInt32(buffer, 20)); // dwFlags
        }
        finally
        {
            Marshal.FreeHGlobal(buffer);
        }
    }
}
