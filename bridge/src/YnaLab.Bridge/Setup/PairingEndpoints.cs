using System.Security.Cryptography;
using YnaLab.Bridge.Config;
using YnaLab.Bridge.Security;
using YnaLab.Bridge.SystemInfo;

namespace YnaLab.Bridge.Setup;

/// <summary>POST /pair for the phone; the page with the code for this PC only (docs/api.md, "Pairing").</summary>
public static class PairingEndpoints
{
    public sealed record PairRequest(string? Code, string? DeviceName);

    /// <summary>How long a page opened after a pairing confirms it, before showing a new code.</summary>
    private static readonly TimeSpan ConfirmationTime = TimeSpan.FromMinutes(2);

    public static void MapPairing(this WebApplication app)
    {
        app.MapPost("/pair", (PairRequest req, HttpContext ctx, PairingService pairing, ConfigStore config) =>
        {
            var result = pairing.TryPair(req.Code, req.DeviceName, ctx.Connection.RemoteIpAddress);
            if (result.Ok) return Results.Ok(new { token = result.Token, id = config.BridgeId, name = PcName.Display });
            return result.Error == "bloccato"
                ? Results.Json(new { error = "troppi tentativi, riprova tra 5 minuti" }, statusCode: 429)
                : Results.Json(new { error = "codice errato" }, statusCode: 401);
        });

        app.MapGet("/pairing", (HttpContext ctx, PairingService pairing, ConfigStore config, INetworkAdapters adapters,
            BridgeOptions options, TimeProvider time) =>
        {
            if (!IsThisPc(ctx)) return Results.StatusCode(StatusCodes.Status403Forbidden);

            var nonce = Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(16));
            ctx.Response.Headers.ContentSecurityPolicy =
                $"default-src 'none'; script-src 'nonce-{nonce}'; style-src 'nonce-{nonce}'; connect-src 'self'; "
                + "base-uri 'none'; form-action 'none'; frame-ancestors 'none'";
            ctx.Response.Headers.CacheControl = "no-store";
            ctx.Response.Headers.XContentTypeOptions = "nosniff";
            ctx.Response.Headers["Referrer-Policy"] = "no-referrer";

            var now = time.GetUtcNow();
            if (pairing.Last is { } phone && now - phone.At < ConfirmationTime && !ctx.Request.Query.ContainsKey("altro"))
                return Results.Content(PairingPage.Paired(PcName.Display, phone.Name, nonce), "text/html; charset=utf-8");

            var offer = pairing.Offer();
            var addresses = PcAddresses.Of(adapters.Connected(), PcName.Local);
            var qr = addresses.Count == 0
                ? null
                : QrSvg.Draw(PairingLink.Build(config.BridgeId, PcName.Display, offer.Code, options.Port, addresses),
                    "Codice da inquadrare con l'app YNA Lab");
            var view = new PairingView(PcName.Display, offer.Code, offer.ExpiresAt - now, Stamp(offer, addresses),
                addresses.FirstOrDefault()?.Host, qr);
            return Results.Content(PairingPage.Waiting(view, nonce), "text/html; charset=utf-8");
        });

        // The page asks this every two seconds and loads itself again when the answer changes.
        app.MapGet("/pairing/state", (HttpContext ctx, PairingService pairing, INetworkAdapters adapters) => IsThisPc(ctx)
            ? Results.Ok(new { stamp = Stamp(pairing.Offer(), PcAddresses.Of(adapters.Connected(), PcName.Local)) })
            : Results.StatusCode(StatusCodes.Status403Forbidden));
    }

    private static bool IsThisPc(HttpContext ctx) =>
        NetworkGuard.IsLoopback(ctx.Connection.RemoteIpAddress) && HostGuard.IsLocalhost(ctx.Request.Host);

    private static string Stamp(PairingOffer offer, IReadOnlyList<PcAddress> addresses) =>
        $"{offer.Id} {string.Join(' ', addresses.Select(a => a.Host))}";
}
