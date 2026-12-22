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
        Unmute();
    }

    private void Wake() => _wake.Writer.TryWrite(true);

    private void Unmute()
    {
        if (_mutedApp is null) return;
        try { volume.SetAppMuted(_mutedApp, false); } catch { }
        _mutedApp = null;
    }
}
