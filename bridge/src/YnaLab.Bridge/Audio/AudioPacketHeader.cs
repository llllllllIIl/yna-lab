using System.Buffers.Binary;

namespace YnaLab.Bridge.Audio;

/// <summary>The sixteen bytes before the sound in every binary message of /ws/audio (docs/api.md).</summary>
public static class AudioPacketHeader
{
    public const int Size = 16;
    private const byte Version = 1, LostFlag = 1, SilenceFlag = 2;

    public static void Write(Span<byte> target, bool lost, bool silence, int frames, uint number, long milliseconds)
    {
        target[0] = Version;
        target[1] = (byte)((lost ? LostFlag : 0) | (silence ? SilenceFlag : 0));
        BinaryPrimitives.WriteUInt16LittleEndian(target[2..], (ushort)frames);
        BinaryPrimitives.WriteUInt32LittleEndian(target[4..], number);
        BinaryPrimitives.WriteInt64LittleEndian(target[8..], milliseconds);
    }
}
