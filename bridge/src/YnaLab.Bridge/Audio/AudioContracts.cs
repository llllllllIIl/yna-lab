namespace YnaLab.Bridge.Audio;

public sealed record PcmFormat(int SampleRate, int Channels);

/// <summary>
/// One block of interleaved float samples. They are valid only during the call. <paramref name="capturedAt"/> is the
/// <see cref="TimeProvider"/> timestamp of the first one.
/// </summary>
public readonly ref struct PcmBlock(PcmFormat format, long capturedAt, ReadOnlySpan<float> samples)
{
    public PcmFormat Format { get; } = format;
    public long CapturedAt { get; } = capturedAt;
    public ReadOnlySpan<float> Samples { get; } = samples;
}

/// <summary>Everything the PC plays on its default output device.</summary>
public interface IPcmSource
{
    /// <summary>Raised on the capture thread, which must never wait: a late answer loses sound.</summary>
    event Action<PcmBlock> Data;

    /// <summary>
    /// Capture must be started again: it ended by itself (with the reason) or Windows now plays on another device
    /// (null). Raised on a thread of the audio system: do not call Stop from here.
    /// </summary>
    event Action<Exception?> Interrupted;

    /// <summary>Opens the present default device. When it throws, nothing is left open.</summary>
    PcmFormat Start();

    /// <summary>Returns when the Data call in progress, if any, has finished. Harmless when nothing is running.</summary>
    void Stop();
}

public enum AudioCodec { Pcm16, Aac, Mp3 }

/// <summary>Dispose ends it at once, from any thread and more than once: a Write that is waiting fails.</summary>
public interface IAudioEncoder : IDisposable
{
    /// <summary>Takes interleaved stereo float samples; waits while the encoder is busy. Throws <see cref="IOException"/> once it is gone.</summary>
    void Write(ReadOnlySpan<float> samples);
}

public interface IEncoderFactory
{
    /// <summary><paramref name="output"/> gets the encoded bytes on a thread of the encoder.</summary>
    IAudioEncoder Start(AudioCodec codec, int inputRate, int outputRate, Action<ReadOnlyMemory<byte>> output);
}

public interface IKeepAwake
{
    void Acquire();
    void Release();
}

/// <summary>The sound cannot be captured or encoded. The message is for the user.</summary>
public sealed class AudioUnavailableException(string message, Exception? cause = null) : Exception(message, cause);
