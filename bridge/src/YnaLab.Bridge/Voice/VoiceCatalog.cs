namespace YnaLab.Bridge.Voice;

internal sealed record PackFile(string Name, long Size, string Sha256);

/// <summary>Files that only make sense together. The address is the one of a fixed revision, never of "main".</summary>
internal sealed record VoicePack(string Id, Uri Address, IReadOnlyList<PackFile> Files)
{
    public long TotalSize { get; } = Files.Sum(f => f.Size);

    public string Fingerprint { get; } = string.Join('|', Files.Select(f => f.Name + ":" + f.Sha256));
}

/// <summary>Supertonic 3, int8, as published for sherpa-onnx: ten Italian voices in one download.</summary>
internal static class VoiceCatalog
{
    public static readonly VoicePack Pack = new("supertonic-3-int8",
        new Uri("https://huggingface.co/csukuangfj2/sherpa-onnx-supertonic-3-tts-int8-2026-05-11/resolve/cca5a0e6c96e1d2c720986bf7e75fcc81dee3ae4/"),
        [
            new("duration_predictor.int8.onnx", 3_700_147, "c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db"),
            new("text_encoder.int8.onnx", 36_416_150, "c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff"),
            new("vector_estimator.int8.onnx", 78_400_833, "20cd86fa5c6effedfda0e7cffe5b0569ca401c440a0c3a1d72bf39286c0db3fd"),
            new("vocoder.int8.onnx", 25_991_073, "e923d60f53f95eb1ce235f1dc33ec56d9c057823c96fa6f8acf98f32b0da6152"),
            new("unicode_indexer.bin", 262_144, "8402ca48e5189a8950138580b0fff64db6f072f24ac07cd54ba8b2fbb9883b30"),
            new("voice.bin", 517_168, "67d5209b0ee8ce6c74105ffbe12fe6a7628aea3b4ba2fcb308a4a67938a93ce8"),
            new("tts.json", 8_253, "42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09"),
        ]);

    /// <summary>In the order of voice.bin: the position is the number the engine wants.</summary>
    private static readonly (string Id, string Name, string Description)[] Voices =
    [
        ("F1", "Donna 1", "Calma, un po' bassa"),
        ("F2", "Donna 2", "Allegra e giovane"),
        ("F3", "Donna 3", "Chiara, da annunciatrice"),
        ("F4", "Donna 4", "Decisa ed espressiva"),
        ("F5", "Donna 5", "Gentile e morbida"),
        ("M1", "Uomo 1", "Vivace e sicuro"),
        ("M2", "Uomo 2", "Profondo e serio"),
        ("M3", "Uomo 3", "Autorevole"),
        ("M4", "Uomo 4", "Morbido e neutro"),
        ("M5", "Uomo 5", "Caldo e tranquillo"),
    ];

    /// <summary>The number of the voice, or -1.</summary>
    public static int NumberOf(string id) => Array.FindIndex(Voices, v => v.Id == id);

    public static IReadOnlyList<VoiceInfo> List(VoicePack pack, bool installed) =>
        [.. Voices.Select(v => new VoiceInfo(v.Id, v.Name, v.Description, installed, (int)Math.Round(pack.TotalSize / 1e6)))];
}
