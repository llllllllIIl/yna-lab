namespace YnaLab.Bridge.History;

public static class HistoryEndpoints
{
    public static void MapHistory(this WebApplication app)
    {
        app.MapGet("/sessions", (SessionRepository repo, int? limit) => Results.Ok(repo.List(limit ?? 50)));

        app.MapGet("/sessions/{id}", (string id, SessionRepository repo) =>
        {
            if (!SessionRepository.IsValidId(id)) return Results.BadRequest(new { error = "id non valido" });
            return repo.Get(id) is { } detail ? Results.Ok(detail) : Results.NotFound(new { error = "sessione non trovata" });
        });
    }
}
