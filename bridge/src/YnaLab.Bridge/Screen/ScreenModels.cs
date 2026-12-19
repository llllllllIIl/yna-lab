namespace YnaLab.Bridge.Screen;

/// <summary>A monitor, in physical pixels of the virtual desktop.</summary>
public sealed record ScreenInfo(int Index, string Name, int X, int Y, int Width, int Height, bool Primary);

/// <summary>Top-down 32-bit BGRA pixels.</summary>
public sealed record Frame(byte[] Bitmap, int Width, int Height);

public interface IScreens
{
    IReadOnlyList<ScreenInfo> List();
    Frame Capture(int index);
}
