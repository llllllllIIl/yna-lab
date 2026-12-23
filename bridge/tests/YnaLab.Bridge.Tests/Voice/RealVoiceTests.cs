using System.Diagnostics;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit.Abstractions;
using YnaLab.Bridge.Voice;

namespace YnaLab.Bridge.Tests.Voice;

/// <summary>
/// With the real voices and the real worker. Only on request, because they are a download of 145 MB:
/// YNALAB_VOICES is their folder, YNALAB_VOICES_OUT a folder for the sounds, to listen to them.
/// </summary>
public class RealVoiceTests(ITestOutputHelper output)
{
    private static readonly string[] Call =
    [
        "Ti ascolto.", "Il rendering è al 62%, mancano 14 minuti.", "Discord e Steam occupano 4,8 GB: vuoi che li chiuda?",
        "Fatto, li ho chiusi e adesso il PC respira.", "Domani alle 10:30 hai il dentista, poi alle 15:00 la riunione con il cliente.",
        "La chat del sito è ferma da ieri: aspetta che tu scelga tra due versioni della pagina iniziale.", "Vuoi che ti legga le due proposte?",
        "La prima è più scura, con il titolo grande; la seconda mette in evidenza le foto e il pulsante per prenotare.",
        "Ho messo la sveglia alle 7:30, nei giorni feriali.", "Va bene, a dopo.",
    ];

    [Fact]
    public async Task A_whole_call()
    {
        if (Environment.GetEnvironmentVariable("YNALAB_VOICES") is not { Length: > 0 } folder) return;
        var program = Path.Combine(AppContext.BaseDirectory, "YnaLab.Bridge.exe");
        using var voice = new VoiceProcess(() => new VoiceChild(program, folder), TimeProvider.System, NullLogger<VoiceProcess>.Instance);
        var clock = Stopwatch.StartNew();
        await voice.WarmAsync(default);
        output.WriteLine($"ready in {clock.ElapsedMilliseconds} ms");
        foreach (var steps in new[] { PcSpeaker.Quick, PcSpeaker.Fine })
        {
            for (var i = 0; i < Call.Length; i++)
            {
                clock.Restart();
                var sound = await voice.SayAsync(new(SpokenItalian.Write(Call[i]), 0, steps), default);
                var took = clock.ElapsedMilliseconds;
                var lasts = sound.Pcm.Length / 2.0 / sound.SampleRate;
                output.WriteLine($"{steps} steps, {Call[i].Length,3} characters: {lasts,4:0.0} s of speech in {took,4} ms");
                Assert.InRange(lasts, 0.3, 30);
                if (Environment.GetEnvironmentVariable("YNALAB_VOICES_OUT") is { Length: > 0 } to) File.WriteAllBytes(Path.Combine(to, $"{steps}-{i}.wav"), Sound.ToWav(sound));
            }
        }
        var worker = Process.GetProcessesByName("YnaLab.Bridge").Where(p => p.MainModule?.FileName == program).ToList();
        output.WriteLine($"memory: {string.Join(", ", worker.Select(p => $"{p.WorkingSet64 / 1_000_000} MB"))}");
        voice.Stop();
        Assert.All(worker, p => Assert.True(p.WaitForExit(5000)));
    }
}
