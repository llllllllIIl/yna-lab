using System.Buffers;
using Microsoft.Win32.SafeHandles;

namespace YnaLab.Bridge.Chats;

/// <summary>Reads session files while Claude Code is writing them.</summary>
internal static class TranscriptFile
{
    /// <param name="next">Where the following line begins.</param>
    public delegate void LineHandler(ReadOnlySpan<byte> line, long offset, long next);

    private const int BufferBytes = 1 << 20;

    /// <summary>A longer line is stepped over: no message is this big, and reading it would take the memory of the whole bridge.</summary>
    private const int LongestLine = 64 << 20;

    public static SafeFileHandle Open(string path) =>
        File.OpenHandle(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);

    /// <summary>
    /// Gives every complete line from <paramref name="offset"/> on. A last line without its end is still being written: it waits for the next time.
    /// </summary>
    public static void ReadLines(SafeFileHandle file, long offset, LineHandler onLine, CancellationToken ct = default)
    {
        var buffer = ArrayPool<byte>.Shared.Rent(BufferBytes);
        try
        {
            var have = 0;
            while (true)
            {
                ct.ThrowIfCancellationRequested();
                var read = RandomAccess.Read(file, buffer.AsSpan(have), offset + have);
                if (read == 0) return;
                var searched = have;
                have += read;

                var start = 0;
                while (buffer.AsSpan(Math.Max(start, searched), have - Math.Max(start, searched)).IndexOf((byte)'\n') is >= 0 and var found)
                {
                    var end = Math.Max(start, searched) + found;
                    var line = buffer.AsSpan(start, end - start).TrimEnd((byte)'\r');
                    if (line.Length > 0) onLine(line, offset + start, offset + end + 1);
                    start = end + 1;
                }
                if (start > 0)
                {
                    Buffer.BlockCopy(buffer, start, buffer, 0, have - start);
                    have -= start;
                    offset += start;
                }
                if (have < buffer.Length) continue;
                if (buffer.Length >= LongestLine)
                {
                    if (NextLine(file, offset + have, buffer, ct) is not { } next) return;
                    offset = next;
                    have = 0;
                    continue;
                }
                var bigger = ArrayPool<byte>.Shared.Rent(buffer.Length * 2);
                Buffer.BlockCopy(buffer, 0, bigger, 0, have);
                ArrayPool<byte>.Shared.Return(buffer);
                buffer = bigger;
            }
        }
        finally
        {
            ArrayPool<byte>.Shared.Return(buffer);
        }
    }

    public static byte[] ReadBytes(SafeFileHandle file, long offset, int length)
    {
        var bytes = new byte[length];
        var have = 0;
        while (have < length && RandomAccess.Read(file, bytes.AsSpan(have), offset + have) is > 0 and var read) have += read;
        return have == length ? bytes : bytes[..have];
    }

    private static long? NextLine(SafeFileHandle file, long offset, byte[] buffer, CancellationToken ct)
    {
        while (RandomAccess.Read(file, buffer, offset) is > 0 and var read)
        {
            ct.ThrowIfCancellationRequested();
            var found = buffer.AsSpan(0, read).IndexOf((byte)'\n');
            if (found >= 0) return offset + found + 1;
            offset += read;
        }
        return null;
    }
}
