using YnaLab.Bridge.Config;

namespace YnaLab.Bridge.Media;

public static class MediaEndpoints
{
    public sealed record VolumeRequest(int Percent);
    public sealed record SettingsRequest(bool? AdMute);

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

        app.MapGet("/media/artwork", async (IMediaController media) =>
            await media.GetArtworkAsync() is { } art ? Results.File(art.Bytes, art.ContentType) : Results.NotFound());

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
