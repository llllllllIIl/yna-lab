namespace YnaLab.Bridge.History;

public static class HistoryEndpoints
{
    public static void MapHistory(this WebApplication app)
    {
        app.MapGet("/sessions", async (SessionRepository repo, int? limit, CancellationToken ct) => Results.Ok(await repo.ListAsync(limit ?? 50, ct)));

        app.MapGet("/sessions/{id}", async (string id, SessionRepository repo, CancellationToken ct) =>
        {
            if (!SessionRepository.IsValidId(id)) return Results.BadRequest(new { error = "id non valido" });
            return await repo.GetAsync(id, ct) is { } detail ? Results.Ok(detail) : Results.NotFound(new { error = "sessione non trovata" });
        });
    }
}
