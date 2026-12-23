using System.Net;
using Microsoft.Extensions.DependencyInjection.Extensions;

namespace YnaLab.Bridge.Screen.Video;

/// <summary>The monitors of the PC on the phone (docs/api.md, "/ws/video"). One phone for each monitor: the last one wins.</summary>
public sealed class VideoHub(VideoTools tools, IDisplay display, IHostApplicationLifetime life)
{
    private const int HomeStart = 8_000_000, HomeLink = 100_000_000, AwayStart = 3_000_000, AwayLink = 12_000_000, Most = 12_000_000;
    private static readonly IPNetwork Tailscale = IPNetwork.Parse("100.64.0.0/10");
    private readonly Dictionary<int, VideoSession> _watching = [];

    public async Task HandleAsync(HttpContext ctx)
    {
        if (!ctx.WebSockets.IsWebSocketRequest)
        {
            ctx.Response.StatusCode = StatusCodes.Status400BadRequest;
            return;
        }
        var screen = int.TryParse(ctx.Request.Query["screen"], out var n) ? n : 0;
        var codec = ctx.Request.Query["codec"] == VideoFormat.Jpeg ? VideoFormat.Jpeg : VideoFormat.H264;
        using var socket = await ctx.WebSockets.AcceptWatchedAsync();
        using var over = CancellationTokenSource.CreateLinkedTokenSource(ctx.RequestAborted, life.ApplicationStopping);
        var from = ctx.Connection.RemoteIpAddress;
        var isAway = from is not null && Tailscale.Contains(from.IsIPv4MappedToIPv6 ? from.MapToIPv4() : from);
        var session = new VideoSession(socket, screen, codec, isAway ? new(AwayStart, Most, AwayLink) : new(HomeStart, Most, HomeLink), tools);

        VideoSession? before;
        lock (_watching)
        {
            _watching.TryGetValue(screen, out before);
            _watching[screen] = session;
        }
        try
        {
            if (before is not null) await before.LeaveAsync();
            using (display.KeepOn()) await session.RunAsync(over.Token);
        }
        finally
        {
            lock (_watching)
                if (_watching.GetValueOrDefault(screen) == session) _watching.Remove(screen);
        }
    }
}

public static class VideoModule
{
    public static void AddVideo(this IServiceCollection services)
    {
        services.TryAddSingleton<IVideoFeeds, VideoFeeds>();
        services.TryAddSingleton<IDesktop, WindowsDesktop>();
        services.TryAddSingleton<IDisplay, WindowsDisplay>();
        services.TryAddSingleton(sp => new VideoTools(sp.GetRequiredService<IScreens>(), sp.GetRequiredService<IVideoFeeds>(),
            sp.GetRequiredService<IDesktop>(), sp.GetRequiredService<IInputInjector>(), sp.GetRequiredService<ILogger<VideoHub>>()));
        services.AddSingleton<VideoHub>();
    }

    public static void MapVideo(this WebApplication app) => app.Map("/ws/video", (HttpContext ctx, VideoHub hub) => hub.HandleAsync(ctx));
}
