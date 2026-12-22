using Microsoft.Extensions.DependencyInjection.Extensions;
using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Media;

namespace YnaLab.Bridge.Events;

/// <summary>/ws/events and the notifications (docs/api.md, "Events" and "Notifications").</summary>
public static class EventsModule
{
    public static void AddEvents(this IServiceCollection services)
    {
        services.TryAddSingleton<EventBus>();
        services.TryAddSingleton<IEventBus>(sp => sp.GetRequiredService<EventBus>());
        services.TryAddSingleton<EventSocket>();
        services.TryAddSingleton<IPcState, NothingToTell>();
        services.TryAddSingleton<PcReader>();
        services.TryAddSingleton<LiveTopics>();
        services.TryAddSingleton<Notifications>();
        services.TryAddSingleton<NotificationRules>();
        services.TryAddSingleton<IUserPresence, WindowsUserPresence>();
    }

    /// <summary>From here on the bridge looks at the chats and at the PC by itself. The tests decide on their own when to look.</summary>
    public static void FollowChanges(this IServiceCollection services)
    {
        services.AddHostedService(sp => sp.GetRequiredService<ChatMonitor>());
        services.AddHostedService(sp => sp.GetRequiredService<LiveTopics>());
    }

    public static void MapEvents(this WebApplication app)
    {
        EventSocket.Map(app);
        NotificationEndpoints.Map(app);
    }

    /// <summary>Until the module that reads the PC is connected.</summary>
    private sealed class NothingToTell : IPcState
    {
        public object? Status() => null;
        public Task<MediaState?> MediaAsync() => Task.FromResult<MediaState?>(null);
        public int? Volume() => null;
    }
}
