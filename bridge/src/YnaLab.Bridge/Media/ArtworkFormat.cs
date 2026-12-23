using System.Drawing;
using System.Drawing.Imaging;

namespace YnaLab.Bridge.Media;

public static class ArtworkFormat
{
    /// <summary>JPEG and PNG as they are, other pictures as PNG. Null for anything else. The declared type is not trusted: players get it wrong.</summary>
    public static Artwork? Read(byte[]? picture)
    {
        if (picture is null or []) return null;
        if (picture.AsSpan().StartsWith((ReadOnlySpan<byte>)[0xFF, 0xD8, 0xFF])) return new Artwork(picture, "image/jpeg");
        if (picture.AsSpan().StartsWith((ReadOnlySpan<byte>)[0x89, 0x50, 0x4E, 0x47])) return new Artwork(picture, "image/png");
        try
        {
            using var image = Image.FromStream(new MemoryStream(picture));
            using var png = new MemoryStream();
            image.Save(png, ImageFormat.Png);
            return new Artwork(png.ToArray(), "image/png");
        }
        catch (Exception ex) when (ex is ArgumentException or System.Runtime.InteropServices.ExternalException)
        {
            return null;
        }
    }
}
