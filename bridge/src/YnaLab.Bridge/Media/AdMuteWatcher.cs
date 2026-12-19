using YnaLab.Bridge.Config;

namespace YnaLab.Bridge.Media;

/// <summary>
/// Once a second: while a Spotify ad plays, mutes the app playing it (Spotify or the browser);
/// unmutes when the ad is over, when the setting is turned off, and when the bridge stops.
/// Nothing is skipped or reloaded: the ad keeps playing, silently.
/// </summary>
public sealed class AdMuteWatcher(IMediaController media, IVolumeController volume, ConfigStore config) : BackgroundService
{
    private string? _mutedApp;

    public async Task TickAsync()
    {
        MediaState? state = null;
        var enabled = config.Load().AdMute;
        if (enabled)
        {
            try { state = await media.GetAsync(); } catch { /* media session unavailable: treat as no ad */ }
        }

        if (enabled && state is { IsAd: true, SourceApp: { } app })
        {
            if (_mutedApp is null)
            {
                volume.SetAppMuted(app, true);
                _mutedApp = app;
            }
            return;
        }
        Unmute();
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(1));
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                try { await TickAsync(); } catch { /* keep watching */ }
            }
        }
        catch (OperationCanceledException) { }
    }

    public override async Task StopAsync(CancellationToken cancellationToken)
    {
        await base.StopAsync(cancellationToken);
        Unmute();
    }

    private void Unmute()
    {
        if (_mutedApp is null) return;
        try { volume.SetAppMuted(_mutedApp, false); } catch { }
        _mutedApp = null;
    }
}
