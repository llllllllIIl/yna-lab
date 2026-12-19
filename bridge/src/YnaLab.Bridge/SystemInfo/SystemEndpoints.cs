namespace YnaLab.Bridge.SystemInfo;

/// <summary>Whether audio is currently streamed to the phone (implemented by the audio broadcaster).</summary>
public interface IStreamingState
{
    bool IsStreaming { get; }
}

/// <summary>Remembers when a requested shutdown will happen, until it is cancelled.</summary>
public sealed class ShutdownState(TimeProvider time)
{
    private DateTimeOffset? _at;

    public DateTimeOffset? At => _at is { } at && at > time.GetUtcNow() ? at : null;

    public void Schedule(TimeSpan delay) => _at = time.GetUtcNow() + delay;

    public void Clear() => _at = null;
}

public static class SystemEndpoints
{
    public sealed record ShutdownRequest(int DelayMinutes);

    public static void MapSystem(this WebApplication app)
    {
        app.MapGet("/status", (ISystemStats stats, IStreamingState streaming, ShutdownState shutdown) =>
        {
            var s = stats.Read();
            return Results.Ok(new
            {
                hostname = Environment.MachineName,
                cpu = s.CpuPercent,
                ram = s.RamPercent,
                gpu = s.GpuPercent,
                streaming = streaming.IsStreaming,
                shutdownAt = shutdown.At?.ToString("O"),
            });
        });

        app.MapPost("/actions/lock", (ISystemActions a) => { a.Lock(); return Results.NoContent(); });
        app.MapPost("/actions/sleep", (ISystemActions a) => { a.Sleep(); return Results.NoContent(); });

        app.MapPost("/actions/shutdown", (ShutdownRequest req, ISystemActions a, ShutdownState state) =>
        {
            if (req.DelayMinutes is < 0 or > 120)
                return Results.BadRequest(new { error = "il ritardo deve essere tra 0 e 120 minuti" });
            var delay = TimeSpan.FromMinutes(req.DelayMinutes);
            a.Shutdown((int)delay.TotalSeconds);
            state.Schedule(delay);
            return Results.NoContent();
        });

        app.MapPost("/actions/cancel-shutdown", (ISystemActions a, ShutdownState state) =>
        {
            a.CancelShutdown();
            state.Clear();
            return Results.NoContent();
        });
    }
}
