namespace YnaLab.Bridge.Screen;

public static class ScreenEndpoints
{
    public static void MapScreens(this WebApplication app)
    {
        app.MapGet("/screens", (IScreens screens) => Results.Ok(screens.List()));

        app.MapGet("/screens/{index:int}/snapshot.jpg", (int index, IScreens screens, int? quality, int? maxWidth) =>
        {
            if (index < 0 || index >= screens.List().Count) return Results.NotFound(new { error = "schermo non trovato" });
            var jpeg = JpegEncoder.Encode(screens.Capture(index), quality ?? 70, maxWidth ?? 1280);
            return Results.File(jpeg, "image/jpeg");
        });
    }
}
