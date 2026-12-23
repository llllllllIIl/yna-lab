namespace YnaLab.Bridge.Screen.Video;

/// <summary>H.264 Annex B helpers: 00 00 01 (or 00 00 00 01) + NAL unit, repeated.</summary>
public static class AnnexB
{
    /// <summary>Removes delimiters (type 9) and filler (type 12): the phone does not need them and filler wastes data.</summary>
    public static byte[] Strip(byte[] unit)
    {
        var units = Units(unit).Where(u => u.Type is not (9 or 12)).ToList();
        var o = new byte[units.Sum(u => 4 + u.End - u.Start)];
        var at = 0;
        foreach (var (start, end, _) in units)
        {
            o[at + 3] = 1; // 00 00 00 01
            Buffer.BlockCopy(unit, start, o, at + 4, end - start);
            at += 4 + end - start;
        }
        return o;
    }

    /// <summary>Payload ranges (without start codes) and NAL type of each unit.</summary>
    public static List<(int Start, int End, int Type)> Units(ReadOnlySpan<byte> d)
    {
        var list = new List<(int, int, int)>();
        var start = -1;
        for (var i = 0; i + 2 < d.Length;)
        {
            var rel = d[i..].IndexOf((ReadOnlySpan<byte>)[0, 0, 1]);
            if (rel < 0) break;
            var at = i + rel;
            if (start >= 0) Add(d, start, at);
            start = at + 3;
            i = start;
        }
        if (start >= 0 && start < d.Length) Add(d, start, d.Length);
        return list;

        void Add(ReadOnlySpan<byte> x, int s, int e)
        {
            while (e > s && x[e - 1] == 0) e--; // zero of a 4-byte start code, or trailing zeros
            if (e > s) list.Add((s, e, x[s] & 0x1F));
        }
    }
}
