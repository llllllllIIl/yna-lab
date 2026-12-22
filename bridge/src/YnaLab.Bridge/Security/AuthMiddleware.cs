using YnaLab.Bridge.Config;
using YnaLab.Bridge.SystemInfo;

namespace YnaLab.Bridge.Security;

/// <summary>
/// 403 for addresses outside the home network or Tailscale; 401 without a valid device token; 503 while the
/// settings cannot be read, because then nobody knows whether the token is valid.
/// Public routes: /health, /pair, /pairing (the last one loopback only). /mcp guards itself.
/// </summary>
public sealed class AuthMiddleware(RequestDelegate next, TokenStore tokens)
{
    private static readonly string[] PublicPaths = ["/health", "/pair", "/pairing", "/mcp"];

    public async Task InvokeAsync(HttpContext ctx)
    {
        try
        {
            await CheckAsync(ctx);
        }
        catch (ConfigUnavailableException ex) when (!ctx.Response.HasStarted)
        {
            ctx.Response.StatusCode = StatusCodes.Status503ServiceUnavailable;
            ctx.Response.Headers.RetryAfter = "2";
            await ctx.Response.WriteAsJsonAsync(new { error = ex.Message });
        }
    }

    private async Task CheckAsync(HttpContext ctx)
    {
        var remote = ctx.Connection.RemoteIpAddress;
        if (!NetworkGuard.IsAllowed(remote) || !HostGuard.IsAllowed(ctx.Request.Host, PcName.Local))
        {
            ctx.Response.StatusCode = StatusCodes.Status403Forbidden;
            return;
        }

        var path = ctx.Request.Path;
        if (path.StartsWithSegments("/mcp"))
        {
            // Only Claude Code started by this bridge, on this PC, with this run's secret.
            var secret = ctx.RequestServices.GetRequiredService<Chat.McpSecret>().Value;
            var sent = ctx.Request.Headers[Chat.McpSecret.Header].ToString();
            if (!NetworkGuard.IsLoopback(remote)
                || !System.Security.Cryptography.CryptographicOperations.FixedTimeEquals(
                    System.Text.Encoding.UTF8.GetBytes(sent), System.Text.Encoding.UTF8.GetBytes(secret)))
            {
                ctx.Response.StatusCode = StatusCodes.Status403Forbidden;
                return;
            }
            await next(ctx);
            return;
        }

        if (PublicPaths.Any(p => path.StartsWithSegments(p)))
        {
            await next(ctx);
            return;
        }

        if (!tokens.Validate(ReadToken(ctx.Request)))
        {
            ctx.Response.StatusCode = StatusCodes.Status401Unauthorized;
            await ctx.Response.WriteAsJsonAsync(new { error = "non abbinato" });
            return;
        }

        await next(ctx);
    }

    private static string? ReadToken(HttpRequest request)
    {
        var header = request.Headers.Authorization.ToString();
        if (header.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase)) return header[7..].Trim();
        return request.Query["token"].FirstOrDefault();
    }
}
