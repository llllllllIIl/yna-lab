using YnaLab.Bridge.Security;

namespace YnaLab.Bridge.Setup;

public static class PairingEndpoints
{
    public sealed record PairRequest(string? Code, string? DeviceName);

    public static void MapPairing(this WebApplication app)
    {
        app.MapPost("/pair", (PairRequest req, PairingService pairing) =>
        {
            var result = pairing.TryPair(req.Code, req.DeviceName);
            if (result.Ok) return Results.Ok(new { token = result.Token });
            return result.Error == "bloccato"
                ? Results.Json(new { error = "troppi tentativi, riprova tra 5 minuti" }, statusCode: 429)
                : Results.Json(new { error = "codice errato" }, statusCode: 401);
        });

        app.MapGet("/pairing", (HttpContext ctx, PairingService pairing) =>
        {
            if (!NetworkGuard.IsLoopback(ctx.Connection.RemoteIpAddress) || !HostGuard.IsLocalhost(ctx.Request.Host))
                return Results.StatusCode(403);
            var html = $$"""
                <!DOCTYPE html>
                <html lang="it"><head><meta charset="utf-8"><title>YNA Lab — abbinamento</title>
                <meta http-equiv="refresh" content="5">
                <style>
                  body{margin:0;height:100vh;display:grid;place-items:center;background:#050507;color:#e8f9ff;font-family:system-ui,sans-serif}
                  .card{padding:48px 64px;border-radius:24px;background:rgba(255,255,255,.04);border:1px solid rgba(0,210,255,.15);text-align:center}
                  .code{font-size:72px;letter-spacing:12px;font-weight:700;color:#00D2FF;text-shadow:0 0 24px rgba(0,210,255,.5)}
                  p{color:#8aa}
                </style></head>
                <body><div class="card">
                  <p>Codice di abbinamento per l'app YNA Lab</p>
                  <div class="code">{{pairing.CurrentCode}}</div>
                  <p>Inseriscilo nell'app sul telefono. Cambia dopo ogni abbinamento.</p>
                </div></body></html>
                """;
            return Results.Content(html, "text/html; charset=utf-8");
        });
    }
}
