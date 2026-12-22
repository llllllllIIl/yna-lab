using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Common;
using YnaLab.Bridge.Config;

namespace YnaLab.Bridge.Events;

internal static class NotificationEndpoints
{
    private const int MostListed = 200, MostMuted = 500;

    public sealed record ReadRequest(string[]? Ids, bool? All);

    /// <summary>What is left out stays as it is.</summary>
    public sealed record SettingsRequest(bool? Images, bool? Question, bool? Approval, bool? Done, bool? Failed, string[]? Muted);

    public static void Map(WebApplication app)
    {
        app.MapGet("/notifications", (Notifications notifications, int? limit) =>
            Results.Json(notifications.List(Math.Clamp(limit ?? 50, 1, MostListed)), BridgeJson.Options));

        app.MapPost("/notifications/read", (ReadRequest request, Notifications notifications, ChatMonitor monitor) =>
        {
            if (request.All != true && request.Ids is null) return Results.BadRequest(new { error = "Manca quali notifiche segnare come lette." });
            notifications.Read(request.All == true ? null : request.Ids);
            monitor.LookNow();
            return Results.NoContent();
        });

        app.MapGet("/notifications/settings", (ConfigStore config) => Results.Json(config.Load().Notifications ?? new NotificationSettings(), BridgeJson.Options));

        app.MapPost("/notifications/settings", (SettingsRequest request, ConfigStore config) =>
        {
            if (request.Muted is { } muted && (muted.Length > MostMuted || !Array.TrueForAll(muted, id => Guid.TryParse(id, out _))))
                return Results.BadRequest(new { error = "L'elenco delle chat silenziate non è valido." });
            config.Update(c =>
            {
                var now = c.Notifications ?? new NotificationSettings();
                c.Notifications = new NotificationSettings
                {
                    Images = request.Images ?? now.Images,
                    Question = request.Question ?? now.Question,
                    Approval = request.Approval ?? now.Approval,
                    Done = request.Done ?? now.Done,
                    Failed = request.Failed ?? now.Failed,
                    Muted = request.Muted is { } muted ? [.. muted.Distinct(StringComparer.OrdinalIgnoreCase)] : now.Muted,
                };
            });
            return Results.NoContent();
        });
    }
}
