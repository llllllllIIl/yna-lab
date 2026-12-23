using System.Runtime.InteropServices;
using SherpaOnnx;

namespace YnaLab.Bridge.Voice;

/// <summary>One sentence to say.</summary>
/// <param name="Voice">Its number in the catalogue.</param>
/// <param name="Steps">More steps, better sound and more time.</param>
internal sealed record Sentence(string Text, int Voice, int Steps);

/// <summary>Makes the sound of a sentence. Lives only in the worker process, one sentence at a time.</summary>
internal interface IVoiceEngine : IDisposable
{
    SpokenAudio Speak(Sentence sentence);
}

/// <summary>Supertonic 3 through sherpa-onnx. It reads the characters directly, with no dictionary of sounds.</summary>
internal sealed class SupertonicEngine : IVoiceEngine
{
    /// <summary>Measured: with more threads it is not faster.</summary>
    private const int Threads = 2;

    private readonly OfflineTts _tts;

    public SupertonicEngine(string folder)
    {
        string Need(string name) => Path.Combine(folder, name) is var path && File.Exists(path) ? path : throw new FileNotFoundException($"{name} is missing");
        var config = new OfflineTtsConfig();
        config.Model.Supertonic.DurationPredictor = Need("duration_predictor.int8.onnx");
        config.Model.Supertonic.TextEncoder = Need("text_encoder.int8.onnx");
        config.Model.Supertonic.VectorEstimator = Need("vector_estimator.int8.onnx");
        config.Model.Supertonic.Vocoder = Need("vocoder.int8.onnx");
        config.Model.Supertonic.TtsJson = Need("tts.json");
        config.Model.Supertonic.UnicodeIndexer = Need("unicode_indexer.bin");
        config.Model.Supertonic.VoiceStyle = Need("voice.bin");
        config.Model.NumThreads = Threads;
        config.Model.Provider = "cpu";
        config.Model.Debug = 0;
        _tts = new OfflineTts(config);
        // A failed load shows only when it speaks, and the first sentence is the slowest: better now than in the call.
        Speak(new("Ciao.", 0, 2));
    }

    public SpokenAudio Speak(Sentence sentence)
    {
        var options = new OfflineTtsGenerationConfig { Sid = sentence.Voice, Speed = 1, NumSteps = sentence.Steps };
        options.Extra["lang"] = "it";
        OfflineTtsCallbackProgressWithArg goOn = (_, _, _, _) => 1;
        var audio = _tts.GenerateWithConfig(sentence.Text, options, goOn);
        GC.KeepAlive(goOn);
        try
        {
            if (audio.NumSamples == 0) throw new InvalidOperationException("the voice made no sound");
            return new(MemoryMarshal.AsBytes(Sound.ToPcm(audio.Samples, audio.SampleRate).AsSpan()).ToArray(), audio.SampleRate);
        }
        finally { audio.Dispose(); }
    }

    public void Dispose() => _tts.Dispose();
}

internal static class Sound
{
    /// <summary>About -45 dB: under it there is only the breath of the model.</summary>
    private const float Quiet = 0.0056f;

    /// <summary>16-bit samples without the half second of silence that the model puts at both ends; a breath stays between two sentences.</summary>
    public static short[] ToPcm(ReadOnlySpan<float> samples, int rate)
    {
        var (first, last) = (0, samples.Length - 1);
        while (first < last && Math.Abs(samples[first]) < Quiet) first++;
        while (last > first && Math.Abs(samples[last]) < Quiet) last--;
        first = Math.Max(0, first - rate * 60 / 1000);
        last = Math.Min(samples.Length - 1, last + rate * 180 / 1000);
        var pcm = new short[last - first + 1];
        for (var i = 0; i < pcm.Length; i++) pcm[i] = (short)MathF.Round(Math.Clamp(samples[first + i], -1f, 1f) * short.MaxValue);
        return pcm;
    }

    public static byte[] ToWav(SpokenAudio audio)
    {
        var wav = new MemoryStream(44 + audio.Pcm.Length);
        using var w = new BinaryWriter(wav);
        w.Write("RIFF"u8);
        w.Write(36 + audio.Pcm.Length);
        w.Write("WAVEfmt "u8);
        w.Write(16);
        w.Write((short)1); // PCM
        w.Write((short)1); // mono
        w.Write(audio.SampleRate);
        w.Write(audio.SampleRate * 2);
        w.Write((short)2);
        w.Write((short)16);
        w.Write("data"u8);
        w.Write(audio.Pcm.Length);
        w.Write(audio.Pcm);
        return wav.ToArray();
    }
}
