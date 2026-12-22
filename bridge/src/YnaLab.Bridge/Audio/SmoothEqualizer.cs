namespace YnaLab.Bridge.Audio;

/// <summary>
/// Ten peaking filters per channel on interleaved float samples. The filters keep their memory and glide to new
/// gains, so dragging a band makes no clicks. A pre-gain as deep as the combined peak leaves no clipping: it goes
/// down before a band goes up, and comes back only when the bands have arrived.
/// </summary>
public sealed class SmoothEqualizer
{
    private const int StepFrames = 64;
    private const float StepDb = 0.25f;

    private readonly int _sampleRate, _channels;
    private readonly Biquad[][] _filters;
    private readonly float[] _now, _target;
    private float _preGain, _preGainMoving, _preGainArrived;

    public SmoothEqualizer(int sampleRate, int channels, float[] gainsDb)
    {
        (_sampleRate, _channels) = (sampleRate, channels);
        _filters = Enumerable.Range(0, channels).Select(_ => new Biquad[gainsDb.Length]).ToArray();
        _now = new float[gainsDb.Length];
        _target = new float[gainsDb.Length];
        SetTarget(gainsDb);
        _target.CopyTo(_now, 0);
        _preGain = _preGainArrived;
        for (var band = 0; band < _now.Length; band++) Tune(band);
    }

    public void SetTarget(float[] gainsDb)
    {
        var highest = new float[_now.Length];
        for (var band = 0; band < _now.Length; band++)
        {
            _target[band] = EqMath.IsUsable(band, _sampleRate) ? gainsDb[band] : 0;
            highest[band] = Math.Max(_now[band], _target[band]);
        }
        _preGainArrived = -(float)EqMath.PeakGainDb(_target, _sampleRate);
        _preGainMoving = -(float)EqMath.PeakGainDb(highest, _sampleRate);
    }

    public void Process(Span<float> interleaved)
    {
        for (var at = 0; at < interleaved.Length; at += StepFrames * _channels)
        {
            var part = interleaved.Slice(at, Math.Min(interleaved.Length - at, StepFrames * _channels));
            var from = MathF.Pow(10, _preGain / 20);
            Glide();
            Filter(part, from, MathF.Pow(10, _preGain / 20));
        }
    }

    private void Glide()
    {
        var thereIsRoom = _preGain <= _preGainMoving;
        var arrived = true;
        for (var band = 0; band < _now.Length; band++)
        {
            if (_now[band] == _target[band]) continue;
            arrived = false;
            if (_now[band] < _target[band] && !thereIsRoom) continue;
            _now[band] = Toward(_now[band], _target[band]);
            Tune(band);
        }
        _preGain = Toward(_preGain, arrived ? _preGainArrived : Math.Min(_preGain, _preGainMoving));
    }

    private static float Toward(float value, float target) =>
        Math.Abs(target - value) <= StepDb ? target : value + Math.Sign(target - value) * StepDb;

    private void Tune(int band)
    {
        var center = Math.Min(EqPresets.Bands[band], _sampleRate * 0.45);
        foreach (var filters in _filters) filters[band].Tune(EqMath.Coefficients(_sampleRate, center, _now[band]));
    }

    private void Filter(Span<float> samples, float gainFrom, float gainTo)
    {
        var frames = samples.Length / _channels;
        for (var i = 0; i < samples.Length; i++)
        {
            double value = samples[i] * (gainFrom + (gainTo - gainFrom) * (i / _channels) / frames);
            var filters = _filters[i % _channels];
            for (var band = 0; band < filters.Length; band++) value = filters[band].Next(value);
            samples[i] = (float)value;
        }
    }

    /// <summary>NAudio's own filter clears its memory at every change, which is heard as a click.</summary>
    private struct Biquad
    {
        private double _b0, _b1, _b2, _a1, _a2, _s1, _s2;

        public void Tune((double B0, double B1, double B2, double A1, double A2) c) => (_b0, _b1, _b2, _a1, _a2) = c;

        public double Next(double x)
        {
            var y = _b0 * x + _s1;
            _s1 = _b1 * x - _a1 * y + _s2;
            _s2 = _b2 * x - _a2 * y;
            return y;
        }
    }
}
