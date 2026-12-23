using System.Runtime.InteropServices;
using Vortice.DXGI;

namespace YnaLab.Bridge.Screen.Video;

/// <summary>Mouse pointer picture as straight-alpha RGBA, top-down.</summary>
public sealed record PointerShape(int Width, int Height, int HotX, int HotY, byte[] Rgba)
{
    internal static unsafe PointerShape? Read(IDXGIOutputDuplication dup, uint size)
    {
        var raw = new byte[size];
        OutduplPointerShapeInfo info;
        fixed (byte* p = raw)
            if (dup.GetFramePointerShape(size, (IntPtr)p, out _, out info).Failure) return null;
        return From(raw, (int)info.Type, (int)info.Width, (int)info.Height, (int)info.Pitch, info.HotSpot.X, info.HotSpot.Y);
    }

    /// <summary>type: 1 monochrome (AND mask then XOR mask, double height), 2 colour, 4 masked colour.</summary>
    public static PointerShape? From(byte[] raw, int type, int w, int h, int pitch, int hx, int hy)
    {
        if (type == 1) h /= 2;
        if (w <= 0 || h <= 0 || w > 512 || h > 512) return null;
        var o = new byte[w * h * 4];
        for (var y = 0; y < h; y++)
            for (var x = 0; x < w; x++)
            {
                byte r, g, b, a;
                if (type == 1)
                {
                    var and = (raw[y * pitch + x / 8] >> (7 - x % 8)) & 1;
                    var xor = (raw[(y + h) * pitch + x / 8] >> (7 - x % 8)) & 1;
                    // and+xor: 00 black, 01 white, 10 transparent, 11 inverts the screen (drawn as black: the text cursor)
                    (r, a) = (and, xor) switch { (0, 0) => ((byte)0, (byte)255), (0, 1) => ((byte)255, (byte)255), (1, 0) => ((byte)0, (byte)0), _ => ((byte)0, (byte)255) };
                    g = b = r;
                }
                else
                {
                    var i = y * pitch + x * 4;
                    (b, g, r, a) = (raw[i], raw[i + 1], raw[i + 2], raw[i + 3]);
                    if (type == 4) a = a == 0 ? (byte)255 : (byte)((r | g | b) == 0 ? 0 : 255); // mask 0xFF = XOR with the screen
                }
                var k = (y * w + x) * 4;
                (o[k], o[k + 1], o[k + 2], o[k + 3]) = (r, g, b, a);
            }
        return new PointerShape(w, h, hx, hy, o);
    }
}
