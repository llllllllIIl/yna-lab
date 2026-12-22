using System.Buffers;
using System.Buffers.Binary;
using System.Buffers.Text;

namespace YnaLab.Bridge.Chats;

/// <summary>Width and height as the eye sees them, read from the first bytes of a PNG, JPEG, GIF, WebP or BMP.</summary>
internal readonly record struct PictureSize(int Width, int Height)
{
    private const int HeaderBytes = 48 * 1024;

    public bool IsKnown => Width > 0 && Height > 0;

    public static PictureSize OfBase64(ReadOnlySpan<byte> base64)
    {
        // A photo can carry a long preamble (EXIF preview, colour profile) before its size.
        foreach (var take in (ReadOnlySpan<int>)[Math.Min(base64.Length, HeaderBytes / 3 * 4), base64.Length])
        {
            var part = base64[..(take / 4 * 4)];
            var bytes = ArrayPool<byte>.Shared.Rent(Base64.GetMaxDecodedFromUtf8Length(part.Length));
            try
            {
                Base64.DecodeFromUtf8(part, bytes, out _, out var written, isFinalBlock: take == base64.Length);
                var size = Of(bytes.AsSpan(0, written));
                if (size.IsKnown) return size;
            }
            finally
            {
                ArrayPool<byte>.Shared.Return(bytes);
            }
        }
        return default;
    }

    public static PictureSize Of(ReadOnlySpan<byte> file)
    {
        try
        {
            if (file.Length > 1 && file[1..].StartsWith("PNG\r\n"u8))
                return new(BinaryPrimitives.ReadInt32BigEndian(file[16..]), BinaryPrimitives.ReadInt32BigEndian(file[20..]));
            if (file.StartsWith("GIF8"u8))
                return new(BinaryPrimitives.ReadUInt16LittleEndian(file[6..]), BinaryPrimitives.ReadUInt16LittleEndian(file[8..]));
            if (file.StartsWith("BM"u8))
                return new(BinaryPrimitives.ReadInt32LittleEndian(file[18..]), Math.Abs(BinaryPrimitives.ReadInt32LittleEndian(file[22..])));
            if (file.StartsWith("RIFF"u8) && file[8..].StartsWith("WEBP"u8)) return OfWebP(file[12..]);
            if (file.Length > 2 && file[0] == 0xFF && file[1] == 0xD8) return OfJpeg(file);
        }
        catch (Exception e) when (e is ArgumentOutOfRangeException or IndexOutOfRangeException or OverflowException) { } // cut short or damaged
        return default;
    }

    private static PictureSize OfWebP(ReadOnlySpan<byte> chunk)
    {
        if (chunk.StartsWith("VP8X"u8)) return new(1 + Int24(chunk[12..]), 1 + Int24(chunk[15..]));
        if (chunk.StartsWith("VP8L"u8))
        {
            var bits = BinaryPrimitives.ReadUInt32LittleEndian(chunk[9..]);
            return new(1 + (int)(bits & 0x3FFF), 1 + (int)((bits >> 14) & 0x3FFF));
        }
        if (chunk.StartsWith("VP8 "u8))
            return new(BinaryPrimitives.ReadUInt16LittleEndian(chunk[14..]) & 0x3FFF, BinaryPrimitives.ReadUInt16LittleEndian(chunk[16..]) & 0x3FFF);
        return default;
    }

    private static int Int24(ReadOnlySpan<byte> b) => b[0] | b[1] << 8 | b[2] << 16;

    private static PictureSize OfJpeg(ReadOnlySpan<byte> file)
    {
        var sideways = false;
        for (var at = 2; at + 4 <= file.Length;)
        {
            if (file[at] != 0xFF) return default;
            var marker = file[at + 1];
            if (marker == 0xFF) { at++; continue; } // padding
            var length = BinaryPrimitives.ReadUInt16BigEndian(file[(at + 2)..]);
            var isSize = marker is >= 0xC0 and <= 0xCF and not (0xC4 or 0xC8 or 0xCC);
            if (isSize)
            {
                int height = BinaryPrimitives.ReadUInt16BigEndian(file[(at + 5)..]), width = BinaryPrimitives.ReadUInt16BigEndian(file[(at + 7)..]);
                return sideways ? new(height, width) : new(width, height);
            }
            if (marker == 0xE1 && at + 2 + length <= file.Length) sideways = IsSideways(file.Slice(at + 4, length - 2));
            at += 2 + length;
        }
        return default;
    }

    /// <summary>EXIF orientations 5 to 8 are a quarter turn: width and height change places.</summary>
    private static bool IsSideways(ReadOnlySpan<byte> exif)
    {
        if (!exif.StartsWith("Exif\0\0"u8)) return false;
        var tiff = exif[6..];
        var little = tiff[0] == 'I';
        ushort U16(ReadOnlySpan<byte> b) => little ? BinaryPrimitives.ReadUInt16LittleEndian(b) : BinaryPrimitives.ReadUInt16BigEndian(b);
        var directory = little ? BinaryPrimitives.ReadInt32LittleEndian(tiff[4..]) : BinaryPrimitives.ReadInt32BigEndian(tiff[4..]);
        var entries = U16(tiff[directory..]);
        for (var i = 0; i < entries; i++)
        {
            var entry = tiff[(directory + 2 + i * 12)..];
            if (U16(entry) == 0x0112) return U16(entry[8..]) is >= 5 and <= 8;
        }
        return false;
    }
}
