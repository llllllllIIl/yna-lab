using Microsoft.Extensions.DependencyInjection.Extensions;

namespace YnaLab.Bridge.Events;

/// <summary>/ws/events and the notifications (docs/api.md, "Events" and "Notifications").</summary>
public static class EventsModule
{
    public static void AddEvents(this IServiceCollection services)
    {
        services.TryAddSingleton<IEventBus, NoEvents>();
    }

    public static void MapEvents(this WebApplication app)
    {
    }

    private sealed class NoEvents : IEventBus
    {
        public void Publish(object message) { }
        public int Listeners => 0;
        public bool IsWatched(string topic) => false;
        public event Action<int>? Connected { add { } remove { } }
    }
}
