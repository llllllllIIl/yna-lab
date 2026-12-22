using System.Globalization;
using Microsoft.Net.Http.Headers;
using YnaLab.Bridge.Common;
using YnaLab.Bridge.Events;

namespace YnaLab.Bridge.Chats;

internal static class ChatEndpoints
{
    private const int LongestQuery = 200, LongestText = 20_000, SmallestWidth = 32, BiggestWidth = 4096;

    public sealed record ReplyRequest(string? Text, string? Via, string? ClientId);

    public static void Map(WebApplication app)
    {
        var routes = app.MapGroup("/chats").AddEndpointFilter(async (call, next) =>
        {
            await call.HttpContext.RequestServices.GetRequiredService<ChatIndex>().WaitForFirstReadingAsync(call.HttpContext.RequestAborted);
            return await next(call);
        });

        routes.MapGet("", (IChatCatalog chats, string? query, int? limit, string? before) =>
        {
            DateTimeOffset? from = null;
            if (before is not null)
            {
                if (!DateTimeOffset.TryParse(before, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var parsed)) return Bad("Data non valida.");
                from = parsed;
            }
            return Json(chats.List(Words.Cut(query ?? "", LongestQuery), limit ?? 40, from));
        });

        routes.MapGet("/{id}/messages", (string id, IChatCatalog chats, int? limit, string? before) =>
            chats.Messages(id, limit ?? 40, before) is { } page ? Json(page) : NoChat());

        routes.MapGet("/{id}/images/{image}", async (string id, string image, int? w, ChatCatalog chats, HttpContext http) =>
        {
            var width = w is { } asked ? Math.Clamp(asked, SmallestWidth, BiggestWidth) : (int?)null;
            if (chats.ImageTag(id, image, width) is not { } tag) return NoPicture();
            var etag = new EntityTagHeaderValue($"\"{tag}\"");
            http.Response.Headers.CacheControl = "private, no-cache";
            if (http.Request.GetTypedHeaders().IfNoneMatch.Any(known => known.Compare(etag, useStrongComparison: false)))
            {
                http.Response.Headers.ETag = etag.ToString();
                return Results.StatusCode(StatusCodes.Status304NotModified);
            }
            return await chats.ImageAsync(id, image, width, http.RequestAborted) is { } jpeg
                ? Results.Bytes(jpeg, "image/jpeg", entityTag: etag)
                : NoPicture();
        });

        routes.MapPost("/{id}/reply", async (string id, ReplyRequest reply, IChatReplies replies, CancellationToken ct) =>
        {
            if (string.IsNullOrWhiteSpace(reply.Text)) return Bad("Il messaggio è vuoto.");
            if (reply.Text.Length > LongestText) return Bad("Il messaggio è troppo lungo.");
            if (!Guid.TryParse(reply.ClientId, out var clientId)) return Bad("Manca il codice del messaggio.");
            var via = reply.Via ?? ReplyWays.Auto;
            if (!ReplyWays.IsKnown(via)) return Bad("Modo di rispondere sconosciuto.");
            try
            {
                return Results.Json(await replies.SendAsync(id, reply.Text, via, clientId.ToString(), ct), BridgeJson.Options, statusCode: StatusCodes.Status202Accepted);
            }
            catch (ChatNotFoundException)
            {
                return NoChat();
            }
            catch (ReplyRefusedException e)
            {
                return Conflict(e.Message);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                // Without the list of what was sent, the same message could go twice.
                return Results.Json(new { error = "Il PC è occupato in questo momento. Riprova." }, statusCode: StatusCodes.Status503ServiceUnavailable);
            }
        });

        routes.MapPost("/{id}/read", (string id, IChatCatalog chats, Notifications notifications, ChatMonitor monitor) =>
        {
            if (chats.Find(id) is not { } chat) return NoChat();
            notifications.ReadChat(chat.Id);
            monitor.LookNow();
            return Results.NoContent();
        });

        routes.MapPost("/{id}/open", (string id, IChatCatalog chats, LiveSessions live, IChatOpener opener, ILogger<ChatMonitor> log) =>
        {
            if (chats.Find(id) is null) return NoChat();
            live.Refresh();
            if (live.Find(id) is not { } session) return Conflict("Questa chat è chiusa: sul PC non c'è niente da aprire.");
            if (session.DesktopId is not { } desktopId) return Conflict("Questa chat non è aperta nell'app di Claude, ma in un'altra finestra del PC.");
            try
            {
                opener.Open(desktopId);
                return Results.NoContent();
            }
            catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException)
            {
                log.LogWarning("The chat could not be opened on the PC: {Reason}", e.Message);
                return Conflict("Non riesco ad aprire l'app di Claude sul PC.");
            }
        });
    }

    private static IResult Json<T>(T value) => Results.Json(value, BridgeJson.Options);

    private static IResult Bad(string error) => Results.BadRequest(new { error });

    private static IResult Conflict(string error) => Results.Conflict(new { error });

    private static IResult NoChat() => Results.NotFound(new { error = "Questa chat non c'è più." });

    private static IResult NoPicture() => Results.NotFound(new { error = "Questa immagine non c'è più." });
}
