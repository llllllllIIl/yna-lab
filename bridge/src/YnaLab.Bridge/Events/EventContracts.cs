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
