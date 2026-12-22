using Microsoft.Extensions.DependencyInjection.Extensions;

namespace YnaLab.Bridge.Voice;

/// <summary>The PC's voices for the calls (docs/api.md, "Voices").</summary>
public static class VoiceModule
{
    public static void AddVoices(this IServiceCollection services)
    {
        services.TryAddSingleton<ISpeaker, NoSpeaker>();
    }

    public static void MapVoices(this WebApplication app)
    {
    }

    private sealed class NoSpeaker : ISpeaker
    {
        public IReadOnlyList<VoiceInfo> Voices => [];
        public Task WarmAsync(string voice, CancellationToken ct) => Task.CompletedTask;
        public Task<SpokenAudio?> SpeakAsync(string text, string voice, CancellationToken ct) => Task.FromResult<SpokenAudio?>(null);
    }
}
