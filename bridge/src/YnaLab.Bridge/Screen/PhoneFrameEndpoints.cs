using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Screen;

public static class PhoneFrameEndpoints
{
    public const int MaxBytes = 2 * 1024 * 1024;

    /// <summary>POST /phone/frame: one JPEG of the iPhone screen (from the app's screen-recording extension).</summary>
    public static void MapPhoneFrames(this WebApplication app) =>
        app.MapPost("/phone/frame", async (HttpContext ctx, PhoneFrameStore store, TimeProvider time) =>
        {
            if (!string.Equals(ctx.Request.ContentType, "image/jpeg", StringComparison.OrdinalIgnoreCase))
                return Results.StatusCode(StatusCodes.Status415UnsupportedMediaType);
            if (ctx.Request.ContentLength > MaxBytes) return Results.StatusCode(StatusCodes.Status413PayloadTooLarge);

            using var ms = new MemoryStream();
            var buffer = new byte[64 * 1024];
            int n;
            while ((n = await ctx.Request.Body.ReadAsync(buffer, ctx.RequestAborted)) > 0)
            {
                ms.Write(buffer, 0, n);
                if (ms.Length > MaxBytes) return Results.StatusCode(StatusCodes.Status413PayloadTooLarge);
            }
            store.Put(ms.ToArray(), time.GetUtcNow());
            return Results.NoContent();
        });
}
