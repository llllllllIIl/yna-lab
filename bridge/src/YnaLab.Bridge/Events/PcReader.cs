using YnaLab.Bridge.Media;

namespace YnaLab.Bridge.Events;

internal sealed record PlayerState(MediaState? Media, int? Volume);

/// <summary>Asks the PC how it is doing. What does not answer leaves its place empty: a sound card must not hold up the chats.</summary>
internal sealed class PcReader(IPcState pc, ILogger<PcReader> log)
{
    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(2);

    public object? Status() => OrNothing(pc.Status);

    public async Task<PlayerState> PlayerAsync() => new(await MediaAsync(), OrNothing(pc.Volume));

    private async Task<MediaState?> MediaAsync()
    {
        try
        {
            return await pc.MediaAsync().WaitAsync(Patience);
        }
        catch (Exception e)
        {
            // Windows reports a player that is closing in many different ways.
            log.LogDebug("The player did not answer: {Reason}", e.Message);
            return null;
        }
    }

    private T? OrNothing<T>(Func<T?> read)
    {
        try
        {
            return read();
        }
        catch (Exception e)
        {
            log.LogDebug("The state of the PC could not be read: {Reason}", e.Message);
            return default;
        }
    }
}
