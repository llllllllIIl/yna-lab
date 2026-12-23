namespace YnaLab.Bridge.Audio;

/// <summary>
/// Says when the sound inside each AAC frame was captured. The encoder answers later and on another thread, but it
/// gives back exactly the samples it got, one frame late: the first frame holds only its run-up.
/// </summary>
public sealed class EncoderTimeline(int inputRate, int outputRate, long timestampFrequency)
{
    public const int FramesPerPacket = 1024;

    private readonly record struct Mark(long Position, long CapturedAt, bool Lost);

    private readonly Lock _lock = new();
    private readonly Queue<Mark> _ahead = new();
    private Mark _current;
    private bool _started;
    private long _fed, _packets;

    /// <summary>Samples given to the encoder, before they are written: its answer can only come after.</summary>
    public void Fed(long capturedAt, int frames, bool lost)
    {
        lock (_lock)
        {
            var mark = new Mark(_fed, capturedAt, lost);
            if (_started) _ahead.Enqueue(mark);
            else (_current, _started) = (mark, true);
            _fed += frames;
        }
    }

    /// <summary>For the next AAC frame: when its first sample was captured, and whether something is missing before it.</summary>
    public (long CapturedAt, bool Lost) Next()
    {
        lock (_lock)
        {
            var end = (double)_packets++ * FramesPerPacket * inputRate / outputRate;
            var lost = false;
            while (_ahead.TryPeek(out var next) && next.Position < end)
            {
                _current = _ahead.Dequeue();
                lost |= _current.Lost;
            }
            // Counted back from the end: a frame that begins with the silence of a pause belongs to the sound after it.
            var capturedAt = _current.CapturedAt + (end - _current.Position) / inputRate * timestampFrequency
                             - (double)FramesPerPacket / outputRate * timestampFrequency;
            return ((long)capturedAt, lost);
        }
    }
}
