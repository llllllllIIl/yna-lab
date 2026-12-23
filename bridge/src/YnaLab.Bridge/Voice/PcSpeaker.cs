namespace YnaLab.Bridge.Voice;

/// <summary>The voices of the PC, when they have been downloaded.</summary>
internal sealed class PcSpeaker(VoiceStore store, VoiceProcess process, TimeProvider time, ILogger<PcSpeaker> log) : ISpeaker
{
    /// <summary>The best sound, for when there is time.</summary>
    public const int Fine = 8;

    /// <summary>A little rougher, a third quicker: for who is waiting in silence.</summary>
    public const int Quick = 5;

    private static readonly TimeSpan Comfortable = TimeSpan.FromSeconds(2.5);

    private readonly Lock _lock = new();
    private DateTimeOffset _heardUntil;

    public IReadOnlyList<VoiceInfo> Voices => VoiceCatalog.List(store.Pack, store.IsInstalled);

    public Task WarmAsync(string voice, CancellationToken ct) =>
        VoiceCatalog.NumberOf(voice) >= 0 && store.IsInstalled ? process.WarmAsync(ct) : Task.CompletedTask;

    public async Task<SpokenAudio?> SpeakAsync(string text, string voice, CancellationToken ct)
    {
        var number = VoiceCatalog.NumberOf(voice);
        if (number < 0 || !store.IsInstalled) return null;
        var from = time.GetUtcNow();
        try
        {
            var sound = await process.SayAsync(new(SpokenItalian.Write(text), number, StepsNow()), ct);
            var (took, lasts) = (time.GetUtcNow() - from, TimeSpan.FromSeconds(sound.Pcm.Length / 2.0 / sound.SampleRate));
            lock (_lock) _heardUntil = (_heardUntil > time.GetUtcNow() ? _heardUntil : time.GetUtcNow()) + lasts;
            if (took > lasts) log.LogWarning("Voice: {Lasts:0.0} s of speech took {Took:0.0} s", lasts.TotalSeconds, took.TotalSeconds);
            return sound;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            lock (_lock) _heardUntil = default; // interrupted: nobody is listening to what was ready
            throw;
        }
        catch (VoiceException e)
        {
            log.LogWarning(e, "Voice: no sound for a sentence");
            return null;
        }
    }

    /// <summary>While the phone still has something to play there is time for the best sound.</summary>
    private int StepsNow()
    {
        lock (_lock) return _heardUntil - time.GetUtcNow() > Comfortable ? Fine : Quick;
    }
}
