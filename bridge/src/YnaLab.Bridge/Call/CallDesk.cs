using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Config;
using YnaLab.Bridge.Events;

namespace YnaLab.Bridge.Call;

/// <summary>The calls in progress, and one Claude kept ready for the next.</summary>
internal sealed class CallDesk : IHostedService
{
    /// <summary>A Claude that nobody uses is closed after this, unless a phone is there.</summary>
    public static readonly TimeSpan Idle = TimeSpan.FromMinutes(10);
    private const int MostCalls = 3;
    public const string Closing = "Il programma sul PC si sta chiudendo. Richiama tra poco.";

    private readonly IClaudeLauncher _launcher;
    private readonly IOwnSessions _own;
    private readonly CallServices _services;
    private readonly ConfigStore _config;
    private readonly IEventBus _events;
    private readonly ILogger<CallDesk> _log;
    private readonly Lock _lock = new();
    private readonly List<PhoneCall> _calls = []; // the oldest first
    private readonly ITimer _idle;
    private CallSession? _spare;
    private Task? _stopped;

    public CallDesk(IClaudeLauncher launcher, IOwnSessions own, CallServices services, ConfigStore config, IEventBus events, ILogger<CallDesk> log)
    {
        (_launcher, _own, _services, _config, _events, _log) = (launcher, own, services, config, events, log);
        _idle = services.Time.CreateTimer(_ => CloseSpareIfAlone(), null, Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
        events.Connected += _ => Prepare();
    }

    /// <summary>The call with this id, new or continued. Null when the bridge is closing.</summary>
    public PhoneCall? Open(CallHello hello)
    {
        PhoneCall? tooMany = null;
        PhoneCall call;
        lock (_lock)
        {
            if (_stopped is not null) return null;
            if (_calls.FirstOrDefault(c => c.Id == hello.CallId) is { } known) return known;
            if (_calls.Count >= MostCalls)
            {
                tooMany = _calls[0];
                _calls.RemoveAt(0);
            }
            call = new PhoneCall(hello, TakeSession(hello.Model), _services, _log);
            _calls.Add(call);
        }
        tooMany?.Close("Hai iniziato altre chiamate: questa è finita.");
        _ = ForgetAsync(call);
        return call;
    }

    /// <summary>The call that owns a Claude, from the key that its tools send.</summary>
    public PhoneCall? ByKey(string? key)
    {
        lock (_lock) return key is null ? null : _calls.FirstOrDefault(c => c.Key == key);
    }

    /// <summary>Keeps a Claude ready: the first answer of a call must not wait for a program to start.</summary>
    public void Prepare()
    {
        lock (_lock)
        {
            if (_stopped is not null) return;
            _spare ??= NewSession(RememberedModel());
            _spare.Warm();
            _idle.Change(Idle, Timeout.InfiniteTimeSpan);
        }
    }

    public Task StartAsync(CancellationToken ct) => Task.CompletedTask;

    /// <summary>Tells the phones and closes every Claude.</summary>
    public void BeginStop()
    {
        lock (_lock) _stopped ??= StopAllAsync([.. _calls], _spare);
    }

    public Task StopAsync(CancellationToken ct)
    {
        BeginStop();
        return _stopped!;
    }

    private async Task StopAllAsync(List<PhoneCall> calls, CallSession? spare)
    {
        await _idle.DisposeAsync();
        foreach (var call in calls) call.Close(Closing);
        await Task.WhenAll(calls.Select(c => c.Ended).Append(spare?.DisposeAsync().AsTask() ?? Task.CompletedTask));
    }

    private async Task ForgetAsync(PhoneCall call)
    {
        await call.Ended;
        lock (_lock) _calls.Remove(call);
        if (_events.Listeners > 0) Prepare();
    }

    private CallSession TakeSession(string? wanted)
    {
        var model = wanted ?? RememberedModel();
        if (model != RememberedModel()) _config.Update(c => c.CallModel = model);
        var spare = _spare;
        _spare = null;
        if (spare is not null && spare.Model != model)
        {
            _ = spare.DisposeAsync().AsTask();
            spare = null;
        }
        var session = spare ?? NewSession(model);
        session.Warm();
        return session;
    }

    private CallSession NewSession(string model) => new(_launcher, _own, _services.Time, model, _log);

    private string RememberedModel() => _config.Load().CallModel ?? "smart";

    private void CloseSpareIfAlone()
    {
        CallSession? unused = null;
        lock (_lock)
        {
            if (_stopped is not null || _spare is null) return;
            if (_events.Listeners > 0) _idle.Change(Idle, Timeout.InfiniteTimeSpan);
            else (unused, _spare) = (_spare, null);
        }
        if (unused is not null) _ = unused.DisposeAsync().AsTask();
    }
}
