using System.IO.Compression;

namespace YnaLab.Bridge.Diagnostics;

/// <summary>POST /diagnostics/phone (docs/api.md, "Diagnostics").</summary>
public static class DiagnosticsEndpoints
{
    public static void MapDiagnostics(this WebApplication app)
    {
        app.MapPost("/diagnostics/phone", async (HttpContext ctx, PhoneLogStore logs) =>
        {
            var encoding = ctx.Request.Headers.ContentEncoding.ToString();
            var isGzip = encoding.Equals("gzip", StringComparison.OrdinalIgnoreCase);
            if (encoding.Length > 0 && !isGzip) return Results.StatusCode(StatusCodes.Status415UnsupportedMediaType);
            if (ctx.Request.ContentLength > PhoneLogStore.MaxBytes) return TooLarge();
            try
            {
                var body = await ReadAsync(ctx.Request.Body, ctx.RequestAborted);
                if (body is not null && isGzip)
                    body = await ReadAsync(new GZipStream(body, CompressionMode.Decompress), ctx.RequestAborted);
                if (body is null) return TooLarge();
                if (body.Length > 0) logs.Add(body.GetBuffer().AsSpan(0, (int)body.Length));
                return Results.NoContent();
            }
            catch (InvalidDataException)
            {
                return Results.BadRequest(new { error = "il registro è arrivato rovinato" });
            }
        });
    }

    private static IResult TooLarge() =>
        Results.Json(new { error = "il registro è troppo grande" }, statusCode: StatusCodes.Status413PayloadTooLarge);

    /// <summary>The whole content, ready to be read again, or null as soon as it goes over the limit.</summary>
    private static async Task<MemoryStream?> ReadAsync(Stream source, CancellationToken ct)
    {
        var content = new MemoryStream();
        var buffer = new byte[64 * 1024];
        int read;
        while ((read = await source.ReadAsync(buffer, ct)) > 0)
        {
            if (content.Length + read > PhoneLogStore.MaxBytes) return null;
            content.Write(buffer, 0, read);
        }
        content.Position = 0;
        return content;
    }
}
