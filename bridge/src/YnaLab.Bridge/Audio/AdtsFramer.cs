namespace YnaLab.Bridge.Audio;

/// <summary>Cuts ffmpeg's ADTS output into raw AAC frames, without their headers, whatever the pipe's chunks are.</summary>
public sealed class AdtsFramer
{
    private const int ShortHeader = 7, HeaderWithChecksum = 9;
    private byte[] _rest = [];

    public List<byte[]> Push(ReadOnlySpan<byte> chunk)
    {
        byte[] data = [.. _rest, .. chunk];
        var frames = new List<byte[]>();
        var at = 0;
        while (at + ShortHeader <= data.Length)
        {
            var header = (data[at + 1] & 1) == 1 ? ShortHeader : HeaderWithChecksum;
            var length = (data[at + 3] & 3) << 11 | data[at + 4] << 3 | data[at + 5] >> 5;
            if (data[at] != 0xFF || (data[at + 1] & 0xF6) != 0xF0 || length <= header)
            {
                at++;
                continue;
            }
            if (at + length > data.Length) break;
            frames.Add(data[(at + header)..(at + length)]);
            at += length;
        }
        _rest = data[at..];
        return frames;
    }
}
