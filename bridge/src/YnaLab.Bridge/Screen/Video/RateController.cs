namespace YnaLab.Bridge.Screen.Video;

/// <summary>Chooses bitrate, picture size and pictures in flight from how long acknowledgements take. Pure logic, time passed in.</summary>
public sealed class RateController(int startBps, int maxBps, double linkBps, int fps = 60)
{
    public const int MinBps = 600_000;
    private const int Large = 20_000;
    /// <summary>For how long the quickest answer counts as the length of the way: a queue empties much sooner.</summary>
    private const double Memory = 12_000;
    private const int Enough = 4;
    private readonly Queue<(double At, int Bytes)> _acked = new();
    private readonly Queue<(double At, double Rtt)> _recent = new();
    /// <summary>The quickest answers of the last seconds, each quicker than those after it.</summary>
    private readonly LinkedList<(double At, double Rtt)> _quickest = new();
    private double _minRtt = double.MaxValue, _queue, _lastUp, _lastDown = double.MinValue, _calmSince = double.NaN;
    private long _window;

    public int Bitrate { get; private set; } = startBps;

    /// <summary>What the network carries, from how long the large pictures take. Until one has arrived, a guess.</summary>
    public double LinkBps { get; private set; } = linkBps;
    public double RttMs => _minRtt == double.MaxValue ? 0 : _minRtt;
    public double QueueMs => _queue;

    /// <summary>Pictures sent and not yet acknowledged that are allowed: the round trip plus a little slack.</summary>
    public int MaxInFlight => _minRtt == double.MaxValue ? 2 : Math.Clamp((int)Math.Ceiling((_minRtt + 40) * fps / 1000), 2, 10);

    public int Width(int full) => Bitrate switch { < 1_000_000 => Math.Min(full, 960), < 2_500_000 => Math.Min(full, 1280), _ => full };

    /// <summary>Returns true when Bitrate changed. Key pictures are big and slow by nature: they only count as delivered data.</summary>
    public bool OnAck(double nowMs, double rttMs, int bytes, bool key)
    {
        if (double.IsNaN(_calmSince)) _calmSince = nowMs;
        _acked.Enqueue((nowMs, bytes)); _window += bytes;
        while (_acked.Count > 1 && nowMs - _acked.Peek().At > 1000) _window -= _acked.Dequeue().Bytes;
        if (bytes >= Large && _minRtt != double.MaxValue)
            LinkBps = LinkBps * 0.6 + Math.Clamp(bytes * 8000.0 / Math.Max(1, rttMs - _minRtt), MinBps, 200_000_000) * 0.4;
        if (key) return false;

        while (_quickest.Last is { } last && last.Value.Rtt >= rttMs) _quickest.RemoveLast();
        _quickest.AddLast((nowMs, rttMs));
        while (nowMs - _quickest.First!.Value.At > Memory) _quickest.RemoveFirst();
        _minRtt = _quickest.First.Value.Rtt;
        // On the mobile network single answers are often late, with nothing in the way. A queue delays all of them, the quickest too.
        _recent.Enqueue((nowMs, rttMs));
        // With a full network few come back, so the last ones always count.
        while (_recent.Count > Enough && nowMs - _recent.Peek().At > 500) _recent.Dequeue();
        _queue = _recent.Count < Enough ? 0 : _recent.Min(r => r.Rtt) - _minRtt;
        // What got through in the last second.
        var delivered = _window * 8000.0 / Math.Max(300, nowMs - _acked.Peek().At);
        if (_queue > 60 && nowMs - _lastDown > 1000)
        {
            _lastDown = _calmSince = nowMs;
            // Plenty got through and still a queue: the link is full and this is what it carries. With little traffic
            // the delay may just be a busy PC or phone, so step down gently.
            return Change(delivered > 480_000 ? Math.Min(Bitrate, delivered) * 0.85 : Bitrate * 0.85);
        }
        // Go up only when the link is calm and the present bitrate is really being used.
        if (_queue > 25) { _calmSince = nowMs; return false; }
        if (nowMs - _calmSince > 2000 && nowMs - _lastUp > 1000 && nowMs - _lastDown > 5000 && delivered > Bitrate * 0.6)
        {
            _lastUp = nowMs;
            return Change(Bitrate * 1.35);
        }
        return false;
    }

    private bool Change(double bps)
    {
        var v = (int)Math.Clamp(bps, MinBps, maxBps);
        if (v == Bitrate) return false;
        Bitrate = v;
        return true;
    }
}
