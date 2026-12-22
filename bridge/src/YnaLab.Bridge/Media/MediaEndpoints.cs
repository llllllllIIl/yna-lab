using YnaLab.Bridge.Config;

namespace YnaLab.Bridge.Media;

public static class MediaEndpoints
{
    public sealed record VolumeRequest(int Percent);
    public sealed record SeekRequest(long PositionMs);
    public sealed record OpenRequest(string? Query);
    public sealed record SettingsRequest(bool? AdMute);

    private const long MaxPositionMs = 7L * 24 * 60 * 60 * 1000;

    private static readonly Dictionary<string, MediaCommand> Commands = new(StringComparer.OrdinalIgnoreCase)
    {
        ["play"] = MediaCommand.Play,
        ["pause"] = MediaCommand.Pause,
        ["toggle"] = MediaCommand.Toggle,
        ["next"] = MediaCommand.Next,
        ["previous"] = MediaCommand.Previous,
        ["shuffle"] = MediaCommand.ToggleShuffle,
        ["repeat"] = MediaCommand.CycleRepeat,
    };

    public static void MapMedia(this WebApplication app)
    {
        app.MapGet("/media", async (IMediaController media) =>
            await media.GetAsync() is { } state ? Results.Ok(state) : Results.NoContent());

        app.MapGet("/media/artwork", async (string? id, HttpContext ctx, IMediaController media) =>
        {
            var art = await media.GetArtworkAsync(id);
            // An id is always the same picture; without one the answer changes with the song.
            ctx.Response.Headers.CacheControl = art is not null && id is not null ? "private, max-age=31536000, immutable" : "no-store";
            return art is null ? Results.NotFound() : Results.File(art.Bytes, art.ContentType);
        });

        app.MapPost("/media/seek", async (SeekRequest req, IMediaController media) =>
            await media.SeekAsync(TimeSpan.FromMilliseconds(Math.Clamp(req.PositionMs, 0, MaxPositionMs)))
                ? Results.NoContent()
                : Results.Conflict(new { error = "qui non si può andare avanti o indietro nel brano" }));

        app.MapPost("/media/open", (OpenRequest req, IMusicLauncher launcher) =>
        {
            var query = req.Query?.Trim() ?? "";
            if (!SpotifyLink.IsValid(query))
                return Results.BadRequest(new { error = $"scrivi al massimo {SpotifyLink.MaxQueryLength} caratteri, senza andare a capo" });
            launcher.Open(SpotifyLink.For(query, launcher.HasSpotifyApp));
            return Results.NoContent();
        });

        app.MapPost("/media/{command}", async (string command, IMediaController media) =>
        {
            if (!Commands.TryGetValue(command, out var c)) return Results.NotFound(new { error = "comando sconosciuto" });
            await media.CommandAsync(c);
            return Results.NoContent();
        });

        app.MapGet("/volume", (IVolumeController v) => Results.Ok(new { percent = v.GetMasterPercent() }));

        app.MapPost("/volume", (VolumeRequest req, IVolumeController v) =>
        {
            if (req.Percent is < 0 or > 100) return Results.BadRequest(new { error = "il volume deve essere tra 0 e 100" });
            v.SetMasterPercent(req.Percent);
            return Results.NoContent();
        });

        app.MapGet("/settings", (ConfigStore config) => Results.Ok(new { adMute = config.Load().AdMute }));

        app.MapPost("/settings", (SettingsRequest req, ConfigStore config) =>
        {
            var updated = config.Update(c => { if (req.AdMute is { } m) c.AdMute = m; });
            return Results.Ok(new { adMute = updated.AdMute });
        });
    }
}
