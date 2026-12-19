namespace YnaLab.Bridge.Audio;

/// <summary>Interleaved 32-bit float PCM.</summary>
public interface IPcmSource
{
    int SampleRate { get; }
    int Channels { get; }
    event Action<ReadOnlyMemory<byte>> Data;
    void Start();
    void Stop();
}

public interface IMp3Encoder : IDisposable
{
    void Write(ReadOnlySpan<byte> pcm);
    event Action<ReadOnlyMemory<byte>> Mp3;
}

public interface IEncoderFactory
{
    IMp3Encoder Start(int sampleRate, int channels);
}

public interface IKeepAwake
{
    void Acquire();
    void Release();
}
