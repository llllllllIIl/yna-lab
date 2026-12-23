using System.Text.Json.Serialization;

namespace YnaLab.Bridge.Screen;

/// <summary>A monitor, in physical pixels of the virtual desktop. Device: its name for Windows, such as \\.\DISPLAY1.</summary>
public sealed record ScreenInfo(int Index, string Name, int X, int Y, int Width, int Height, bool Primary, [property: JsonIgnore] string? Device = null);

/// <summary>Top-down 32-bit BGRA pixels.</summary>
public sealed record Frame(byte[] Bitmap, int Width, int Height);

public interface IScreens
{
    IReadOnlyList<ScreenInfo> List();
    Frame Capture(int index);

    /// <summary>Without the pointer, for a phone that draws it by itself.</summary>
    Frame Capture(int index, bool withPointer) => Capture(index);
}
