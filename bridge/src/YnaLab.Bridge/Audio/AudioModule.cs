using Microsoft.Extensions.DependencyInjection.Extensions;
using YnaLab.Bridge.SystemInfo;

namespace YnaLab.Bridge.Audio;

/// <summary>The sound of the PC on the phone (docs/api.md, "Audio streaming").</summary>
public static class AudioModule
{
    /// <summary>The sound never pauses: a phone that takes none of it for this long was suspended, and must not keep the PC awake.</summary>
    private static readonly TimeSpan StuckAfter = TimeSpan.FromSeconds(30);

    public sealed record EqRequest(float[]? GainsDb, string? Preset);

    public static void AddAudio(this IServiceCollection services)
    {
        services.TryAddSingleton<IPcmSource, WasapiLoopbackSource>();
        services.TryAddSingleton<IEncoderFactory, FfmpegEncoderFactory>();
        services.TryAddSingleton<IKeepAwake, WindowsKeepAwake>();
        services.AddSingleton<EqState>();
        services.AddSingleton<AudioBroadcaster>();
        services.AddSingleton<IStreamingState>(sp => sp.GetRequiredService<AudioBroadcaster>());
    }

    public static void MapAudio(this WebApplication app)
    {
        app.MapGet("/audio/stream.mp3", async (HttpContext ctx, AudioBroadcaster audio, TimeProvider time) =>
        {
            using var stuck = new CancellationTokenSource(Timeout.InfiniteTimeSpan, time);
            // Without the second one the bridge would play on for half a minute before it closes.
            using var over = CancellationTokenSource.CreateLinkedTokenSource(ctx.RequestAborted, app.Lifetime.ApplicationStopping, stuck.Token);
            var ct = over.Token;
            AudioListener listener;
            try
            {
                listener = await audio.ListenAsync(AudioCodec.Mp3, ct);
            }
            catch (AudioUnavailableException ex)
            {
                ctx.Response.StatusCode = StatusCodes.Status503ServiceUnavailable;
                await ctx.Response.WriteAsJsonAsync(new { error = ex.Message }, CancellationToken.None);
                return;
            }

            using (listener)
            {
                ctx.Response.ContentType = "audio/mpeg";
                ctx.Response.Headers.CacheControl = "no-store";
                ctx.Response.Headers["X-Content-Type-Options"] = "nosniff";
                await ctx.Response.StartAsync(ct);
                try
                {
                    await foreach (var piece in listener.ReadAsync(ct))
                    {
                        stuck.CancelAfter(StuckAfter);
                        await ctx.Response.Body.WriteAsync(piece.Packet.Payload, ct);
                        await ctx.Response.Body.FlushAsync(ct);
                        stuck.CancelAfter(Timeout.InfiniteTimeSpan);
                    }
                }
                catch (OperationCanceledException) { }
                catch (IOException) { }
                catch (AudioUnavailableException) { } // the response ends here: the phone connects again
            }
        });

        app.Map("/ws/audio", AudioSocket.HandleAsync);

        app.MapGet("/audio/eq", (EqState eq) => Results.Ok(new
        {
            gainsDb = eq.Current.GainsDb,
            preset = eq.Current.Preset,
            bands = EqPresets.Bands,
            presets = EqPresets.All.Keys,
        }));

        app.MapPost("/audio/eq", (EqRequest req, EqState eq) =>
        {
            if (!EqPresets.IsValid(req.GainsDb))
                return Results.BadRequest(new { error = "servono 10 valori tra -12 e +12 dB" });
            eq.Set(new EqSettings(req.GainsDb!, string.IsNullOrWhiteSpace(req.Preset) ? "custom" : req.Preset.Trim()));
            return Results.NoContent();
        });
    }
}
