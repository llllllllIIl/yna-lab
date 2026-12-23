using YnaLab.Bridge.Media;

namespace YnaLab.Bridge.Events;

/// <summary>
/// Sends a message to every phone connected to /ws/events. The payload is an object with a "type"
/// (docs/api.md, "Events"); the bus adds the "seq".
/// </summary>
public interface IEventBus
{
    void Publish(object message);

    /// <summary>How many phones are listening now.</summary>
    int Listeners { get; }

    /// <summary>True while at least one connected phone asked for this live topic ("status", "media").</summary>
    bool IsWatched(string topic);

    /// <summary>Raised when a phone connects, with the number of phones now connected.</summary>
    event Action<int>? Connected;
}

/// <summary>What the PC is doing now, for "hello", "status" and "media". The module that reads the PC provides it.</summary>
public interface IPcState
{
    /// <summary>The answer of GET /status.</summary>
    object? Status();

    /// <summary>What is playing, or null. Asked every second while a phone watches, so it has to cost little.</summary>
    Task<MediaState?> MediaAsync();

    /// <summary>From 0 to 100.</summary>
    int? Volume();
}
