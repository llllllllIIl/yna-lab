namespace YnaLab.Bridge.Audio;

public static class AudioEndpoints
{
    public sealed record EqRequest(float[]? GainsDb, string? Preset);

    public static void MapAudio(this WebApplication app)
    {
        app.MapGet("/audio/stream.mp3", async (HttpContext ctx, AudioBroadcaster broadcaster) =>
        {
            var ct = ctx.RequestAborted;
            await using var blocks = broadcaster.Subscribe(ct).GetAsyncEnumerator(ct);
            // The first MoveNext registers the listener and starts capture; a failure there is still an HTTP error.
            Task<bool> next;
            try
            {
                next = blocks.MoveNextAsync().AsTask();
                if (next.IsFaulted) await next;
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                ctx.RequestServices.GetRequiredService<ILogger<AudioBroadcaster>>().LogWarning(ex, "Audio stream failed to start");
                ctx.Response.StatusCode = StatusCodes.Status503ServiceUnavailable;
                await ctx.Response.WriteAsJsonAsync(new { error = "audio del PC non disponibile: " + ex.Message });
                return;
            }

            ctx.Response.ContentType = "audio/mpeg";
            ctx.Response.Headers.CacheControl = "no-store";
            ctx.Response.Headers["X-Content-Type-Options"] = "nosniff";
            await ctx.Response.StartAsync(ct);
            try
            {
                while (await next)
                {
                    await ctx.Response.Body.WriteAsync(blocks.Current, ct);
                    await ctx.Response.Body.FlushAsync(ct);
                    next = blocks.MoveNextAsync().AsTask();
                }
            }
            catch (OperationCanceledException) { }
            catch (IOException) { }
        });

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
