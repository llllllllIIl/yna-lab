namespace YnaLab.Bridge.Voice;

/// <summary>A voice of the PC. Installed false: it can be downloaded (SizeMb).</summary>
public sealed record VoiceInfo(string Id, string Name, string Description, bool Installed, int SizeMb);

/// <summary>16-bit little-endian mono samples.</summary>
public sealed record SpokenAudio(byte[] Pcm, int SampleRate);

/// <summary>Turns a sentence into sound on the PC.</summary>
public interface ISpeaker
{
    IReadOnlyList<VoiceInfo> Voices { get; }

    /// <summary>Loads the voice so that the first sentence is quick. Does nothing if it is not installed.</summary>
    Task WarmAsync(string voice, CancellationToken ct);

    /// <summary>Null when the voice is not installed or fails: the phone then speaks with its own.</summary>
    Task<SpokenAudio?> SpeakAsync(string text, string voice, CancellationToken ct);
}
