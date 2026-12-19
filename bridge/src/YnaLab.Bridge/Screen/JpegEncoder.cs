using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Screen;

public static class JpegEncoder
{
    private static readonly ImageCodecInfo Codec = ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid);

    /// <summary>Fits the width to maxWidth keeping proportions; never enlarges.</summary>
    public static (int W, int H) ScaledSize(int w, int h, int maxWidth)
    {
        if (w <= maxWidth || maxWidth <= 0) return (w, h);
        return (maxWidth, Math.Max(1, (int)Math.Round(h * (double)maxWidth / w)));
    }

    public static byte[] Encode(Frame f, int quality, int maxWidth)
    {
        using var source = ToBitmap(f);
        var (w, h) = ScaledSize(f.Width, f.Height, maxWidth);
        using var output = (w, h) == (f.Width, f.Height) ? null : Scale(source, w, h);

        using var ms = new MemoryStream();
        using var parameters = new EncoderParameters(1);
        parameters.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, (long)Math.Clamp(quality, 10, 95));
        (output ?? source).Save(ms, Codec, parameters);
        return ms.ToArray();
    }

    private static Bitmap ToBitmap(Frame f)
    {
        var bmp = new Bitmap(f.Width, f.Height, PixelFormat.Format32bppArgb);
        var data = bmp.LockBits(new Rectangle(0, 0, f.Width, f.Height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        try
        {
            for (var y = 0; y < f.Height; y++)
                Marshal.Copy(f.Bitmap, y * f.Width * 4, data.Scan0 + y * data.Stride, f.Width * 4);
        }
        finally
        {
            bmp.UnlockBits(data);
        }
        return bmp;
    }

    private static Bitmap Scale(Bitmap source, int w, int h)
    {
        var dest = new Bitmap(w, h, PixelFormat.Format24bppRgb);
        using var g = Graphics.FromImage(dest);
        g.InterpolationMode = InterpolationMode.HighQualityBilinear;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        g.DrawImage(source, 0, 0, w, h);
        return dest;
    }
}
