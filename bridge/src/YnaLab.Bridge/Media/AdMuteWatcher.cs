using System.Threading.Channels;
using YnaLab.Bridge.Config;

namespace YnaLab.Bridge.Media;

/// <summary>
/// While a Spotify ad plays, mutes the app playing it (Spotify or the browser); unmutes when the ad is over, when
/// the setting is turned off, and when the bridge stops. Looks as soon as the song changes and once a second.
/// Nothing is skipped or reloaded: the ad keeps playing, silently.
/// </summary>
public sealed class AdMuteWatcher(IMediaController media, IVolumeController volume, ConfigStore config, TimeProvider? time = null)
    : BackgroundService
{
    private static readonly TimeSpan Interval = TimeSpan.FromSeconds(1);

    private readonly Channel<bool> _wake = Channel.CreateBounded<bool>(new BoundedChannelOptions(1) { FullMode = BoundedChannelFullMode.DropWrite });

    public async Task TickAsync()
    {
        MediaState? state = null;
        var settings = config.Load();
        if (settings.AdMute)
        {
            try { state = await media.GetAsync(); } catch { /* media session unavailable: treat as no ad */ }
        }

        if (state is { IsAd: true, SourceApp: { } app })
        {
            if (settings.MutedApp == app) return;
            Unmute(settings.MutedApp);
            if (volume.SetAppMuted(app, true)) config.Update(c => c.MutedApp = app);
            return;
        }
        Unmute(settings.MutedApp);
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        media.Changed += Wake;
        await using var timer = (time ?? TimeProvider.System).CreateTimer(_ => Wake(), null, Interval, Interval);
        try
        {
            await foreach (var _ in _wake.Reader.ReadAllAsync(stoppingToken))
            {
                try { await TickAsync(); } catch { /* keep watching */ }
            }
        }
        catch (OperationCanceledException) { }
        finally
        {
            media.Changed -= Wake;
        }
    }

    public override async Task StopAsync(CancellationToken cancellationToken)
    {
        await base.StopAsync(cancellationToken);
        try { Unmute(config.Load().MutedApp); } catch (ConfigUnavailableException) { /* nothing was muted without the settings */ }
    }

    private void Wake() => _wake.Writer.TryWrite(true);

    /// <summary>If the app is closed or Windows refuses, the next look tries again.</summary>
    private void Unmute(string? app)
    {
        if (app is null) return;
        try
        {
            if (volume.SetAppMuted(app, false)) config.Update(c => c.MutedApp = null);
        }
        catch { /* no speakers now */ }
    }
}
