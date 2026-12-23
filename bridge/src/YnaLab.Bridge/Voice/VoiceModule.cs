using Microsoft.Extensions.DependencyInjection.Extensions;
using YnaLab.Bridge.Common;
using YnaLab.Bridge.Events;

namespace YnaLab.Bridge.Voice;

/// <summary>The PC's voices for the calls (docs/api.md, "Voices").</summary>
public static class VoiceModule
{
    private const string Sample = "Ciao, sono Claude. Il PC è acceso, e oggi hai due impegni: ti dico tutto quando vuoi.";

    public static void AddVoices(this IServiceCollection services)
    {
        services.TryAddSingleton(VoiceCatalog.Pack);
        services.TryAddSingleton(sp =>
        {
            var http = new HttpClient(new SocketsHttpHandler { ConnectTimeout = TimeSpan.FromSeconds(15) }) { Timeout = Timeout.InfiniteTimeSpan };
            var store = new VoiceStore(Path.Combine(sp.GetRequiredService<BridgeOptions>().DataDir, "voices"), sp.GetRequiredService<VoicePack>(), http,
                sp.GetRequiredService<TimeProvider>(), VoiceStore.FreeSpace, sp.GetRequiredService<ILogger<VoiceStore>>());
            var events = sp.GetRequiredService<IEventBus>();
            store.Changed += install => events.Publish(new { type = "voices", install });
            return store;
        });
        services.TryAddSingleton<Func<IVoiceChild>>(sp => () => new VoiceChild(Environment.ProcessPath!, sp.GetRequiredService<VoiceStore>().Folder));
        services.TryAddSingleton(sp =>
        {
            var (store, start) = (sp.GetRequiredService<VoiceStore>(), sp.GetRequiredService<Func<IVoiceChild>>());
            return new VoiceProcess(() => store.IsInstalled ? start() : throw new VoiceException("the voices are not installed"),
                sp.GetRequiredService<TimeProvider>(), sp.GetRequiredService<ILogger<VoiceProcess>>());
        });
        services.TryAddSingleton<ISpeaker, PcSpeaker>();
    }

    public static void MapVoices(this WebApplication app)
    {
        app.MapGet("/voices", (VoiceStore store) =>
            Results.Json(new { install = store.Now, voices = VoiceCatalog.List(store.Pack, store.IsInstalled) }, BridgeJson.Options));

        app.MapPost("/voices/install", async (VoiceStore store) =>
        {
            await store.InstallAsync();
            return Results.Accepted();
        });

        app.MapDelete("/voices", async (VoiceStore store, VoiceProcess process) =>
        {
            await store.RemoveAsync(process.Stop);
            return Results.NoContent();
        });

        app.MapGet("/voices/{id}/sample", async (string id, VoiceStore store, VoiceProcess process, CancellationToken ct) =>
        {
            var number = VoiceCatalog.NumberOf(id);
            if (number < 0) return Results.NotFound();
            if (!store.IsInstalled) return Results.Conflict(new { error = "Le voci non sono ancora sul PC." });
            var kept = Path.Combine(store.SamplesFolder, VoiceCatalog.List(store.Pack, true)[number].Id + ".wav");
            if (File.Exists(kept)) return Results.File(await File.ReadAllBytesAsync(kept, ct), "audio/wav");
            try
            {
                var wav = Sound.ToWav(await process.SayAsync(new(SpokenItalian.Write(Sample), number, PcSpeaker.Fine), ct));
                Keep(kept, wav);
                return Results.File(wav, "audio/wav");
            }
            catch (VoiceException)
            {
                return Results.Json(new { error = "La voce non risponde. Riprova tra un minuto." }, statusCode: StatusCodes.Status503ServiceUnavailable);
            }
        });
    }

    /// <summary>Not being able to keep it only means making it again.</summary>
    private static void Keep(string path, byte[] wav)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            var half = $"{path}.{Guid.NewGuid():N}";
            File.WriteAllBytes(half, wav);
            File.Move(half, path, overwrite: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
