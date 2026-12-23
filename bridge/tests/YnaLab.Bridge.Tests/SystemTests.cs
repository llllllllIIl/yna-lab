using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.SystemInfo;

namespace YnaLab.Bridge.Tests;

public class FakeSystemActions : ISystemActions
{
    public int Locks, Cancels, Sleeps;
    public int? ShutdownSeconds;
    public void Lock() => Locks++;
    /// <summary>Like Windows, that keeps the first shutdown and refuses a second one.</summary>
    public void Shutdown(int delaySeconds) => ShutdownSeconds ??= delaySeconds;
    public void CancelShutdown() => (Cancels, ShutdownSeconds) = (Cancels + 1, null);
    public void Sleep() => Sleeps++;
}

public sealed class FakeSystemStats(StatsSnapshot snapshot) : ISystemStats
{
    public StatsSnapshot Read() => snapshot;
}

public class SystemTests
{
    private static (TestApp App, FakeSystemActions Actions) Create()
    {
        var actions = new FakeSystemActions();
        var app = new TestApp(s =>
        {
            s.AddSingleton<ISystemActions>(actions);
            s.AddSingleton<ISystemStats>(new FakeSystemStats(new StatsSnapshot(14, 42, 8)));
        });
        return (app, actions);
    }

    [Fact]
    public void Cpu_usage_math() =>
        Assert.Equal(66.7, CpuMath.Usage(new CpuTimes(100, 200, 100), new CpuTimes(400, 700, 500)));

    [Fact]
    public void Cpu_usage_with_no_elapsed_time_is_zero() =>
        Assert.Equal(0, CpuMath.Usage(new CpuTimes(1, 2, 3), new CpuTimes(1, 2, 3)));

    [Fact]
    public async Task Status_returns_stats_from_service()
    {
        var (app, _) = Create();
        using var _app = app;
        var s = await app.CreateAuthorizedClient().GetFromJsonAsync<JsonElement>("/status");
        Assert.Equal(14, s.GetProperty("cpu").GetDouble());
        Assert.Equal(42, s.GetProperty("ram").GetDouble());
        Assert.Equal(8, s.GetProperty("gpu").GetDouble());
        Assert.False(s.GetProperty("streaming").GetBoolean());
        Assert.Equal(JsonValueKind.Null, s.GetProperty("shutdownAt").ValueKind);
    }

    [Fact]
    public async Task Shutdown_calls_action_and_reports_shutdownAt()
    {
        var (app, actions) = Create();
        using var _app = app;
        var client = app.CreateAuthorizedClient();

        var res = await client.PostAsJsonAsync("/actions/shutdown", new { delayMinutes = 5 });

        Assert.Equal(HttpStatusCode.NoContent, res.StatusCode);
        Assert.Equal(300, actions.ShutdownSeconds);
        var s = await client.GetFromJsonAsync<JsonElement>("/status");
        Assert.Equal(JsonValueKind.String, s.GetProperty("shutdownAt").ValueKind);
    }

    [Fact]
    public async Task A_new_shutdown_time_replaces_the_one_before()
    {
        var (app, actions) = Create();
        using var _app = app;
        actions.Shutdown(60); // scheduled before the bridge started
        var client = app.CreateAuthorizedClient();

        await client.PostAsJsonAsync("/actions/shutdown", new { delayMinutes = 5 });
        Assert.Equal(300, actions.ShutdownSeconds);
        await client.PostAsJsonAsync("/actions/shutdown", new { delayMinutes = 60 });
        Assert.Equal(3600, actions.ShutdownSeconds);
    }

    [Fact]
    public async Task A_shutdown_that_windows_refuses_is_not_reported_as_scheduled()
    {
        using var app = new TestApp(s => s.AddSingleton<ISystemActions>(new RefusingActions()));
        var client = app.CreateAuthorizedClient();

        var res = await client.PostAsJsonAsync("/actions/shutdown", new { delayMinutes = 5 });

        Assert.Equal(HttpStatusCode.InternalServerError, res.StatusCode);
        Assert.Contains("spegnimento", await res.Content.ReadAsStringAsync());
        var s = await client.GetFromJsonAsync<JsonElement>("/status");
        Assert.Equal(JsonValueKind.Null, s.GetProperty("shutdownAt").ValueKind);
    }

    [Theory]
    [InlineData(500)]
    [InlineData(-1)]
    public async Task Shutdown_rejects_out_of_range(int minutes)
    {
        var (app, actions) = Create();
        using var _app = app;
        var res = await app.CreateAuthorizedClient().PostAsJsonAsync("/actions/shutdown", new { delayMinutes = minutes });
        Assert.Equal(HttpStatusCode.BadRequest, res.StatusCode);
        Assert.Null(actions.ShutdownSeconds);
    }

    /// <summary>Zero minutes means now: a body without the number must not switch the PC off.</summary>
    [Theory]
    [InlineData("{}")]
    [InlineData("""{"minutes":30}""")]
    public async Task Shutdown_without_a_time_is_refused(string body)
    {
        var (app, actions) = Create();
        using var _app = app;
        var res = await app.CreateAuthorizedClient()
            .PostAsync("/actions/shutdown", new StringContent(body, System.Text.Encoding.UTF8, "application/json"));
        Assert.Equal(HttpStatusCode.BadRequest, res.StatusCode);
        Assert.Null(actions.ShutdownSeconds);
    }

    [Fact]
    public async Task Status_and_windows_agree_when_a_cancel_arrives_during_a_shutdown_request()
    {
        var actions = new SlowActions();
        using var app = new TestApp(s => s.AddSingleton<ISystemActions>(actions));
        var client = app.CreateAuthorizedClient();

        var shutdown = client.PostAsJsonAsync("/actions/shutdown", new { delayMinutes = 5 });
        await actions.Scheduled.Task.WaitAsync(TimeSpan.FromSeconds(30));
        var cancel = client.PostAsync("/actions/cancel-shutdown", null);
        await Task.WhenAny(cancel, Task.Delay(500));
        actions.Answer.Set();
        await Task.WhenAll(shutdown, cancel);

        Assert.Null(actions.ShutdownSeconds);
        var s = await client.GetFromJsonAsync<JsonElement>("/status");
        Assert.Equal(JsonValueKind.Null, s.GetProperty("shutdownAt").ValueKind);
    }

    [Fact]
    public async Task Cancel_shutdown_clears_shutdownAt()
    {
        var (app, actions) = Create();
        using var _app = app;
        var client = app.CreateAuthorizedClient();
        await client.PostAsJsonAsync("/actions/shutdown", new { delayMinutes = 5 });

        var res = await client.PostAsync("/actions/cancel-shutdown", null);

        Assert.Equal(HttpStatusCode.NoContent, res.StatusCode);
        Assert.Null(actions.ShutdownSeconds);
        var s = await client.GetFromJsonAsync<JsonElement>("/status");
        Assert.Equal(JsonValueKind.Null, s.GetProperty("shutdownAt").ValueKind);
    }

    [Fact]
    public async Task Lock_calls_the_action()
    {
        var (app, actions) = Create();
        using var _app = app;
        Assert.Equal(HttpStatusCode.NoContent, (await app.CreateAuthorizedClient().PostAsync("/actions/lock", null)).StatusCode);
        Assert.Equal(1, actions.Locks);
    }

    [Fact]
    public async Task Sleep_answers_first_and_suspends_a_moment_later()
    {
        var time = new FakeTimeProvider();
        var actions = new FakeSystemActions();
        using var app = new TestApp(s =>
        {
            s.AddSingleton<TimeProvider>(time);
            s.AddSingleton<ISystemActions>(actions);
        });
        var client = app.CreateAuthorizedClient();

        Assert.Equal(HttpStatusCode.Accepted, (await client.PostAsync("/actions/sleep", null)).StatusCode);
        Assert.Equal(HttpStatusCode.Accepted, (await client.PostAsync("/actions/sleep", null)).StatusCode); // two taps

        Assert.Equal(0, actions.Sleeps);
        time.Advance(SleepRequest.Delay);
        await Eventually.TrueAsync(() => actions.Sleeps == 1);
        time.Advance(TimeSpan.FromMinutes(1));
        Assert.Equal(1, actions.Sleeps);
    }

    /// <summary>The real call returns when the PC wakes up: a tap received in the meantime must not send it back to sleep.</summary>
    [Fact]
    public async Task A_second_tap_never_suspends_the_pc_that_has_just_woken_up()
    {
        var time = new FakeTimeProvider();
        var actions = new SleepingActions();
        var sleep = new SleepRequest(actions, time, NullLogger<SleepRequest>.Instance);

        sleep.Start();
        time.Advance(SleepRequest.Delay);
        await actions.Asleep.Task.WaitAsync(TimeSpan.FromSeconds(30));
        sleep.Start();
        actions.WakeUp.Set();
        time.Advance(TimeSpan.FromMinutes(1));
        await Eventually.TrueAsync(() => !sleep.IsPending);
        Assert.Equal(1, actions.Sleeps);

        sleep.Start(); // later it works again
        time.Advance(SleepRequest.Delay);
        await Eventually.TrueAsync(() => actions.Sleeps == 2);
    }

    [Fact]
    public async Task A_pc_that_cannot_sleep_leaves_a_line_in_the_log()
    {
        var time = new FakeTimeProvider();
        var log = new ListLogger<SleepRequest>();
        var sleep = new SleepRequest(new InsomniacActions(), time, log);

        sleep.Start();
        time.Advance(SleepRequest.Delay);

        await Eventually.TrueAsync(() => !sleep.IsPending);
        Assert.Contains("non supportato", log.Lines.Single().Text);
    }

    private sealed class SleepingActions : FakeSystemActions, ISystemActions
    {
        public readonly TaskCompletionSource Asleep = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public readonly ManualResetEventSlim WakeUp = new();
        void ISystemActions.Sleep()
        {
            Interlocked.Increment(ref Sleeps);
            Asleep.TrySetResult();
            WakeUp.Wait(TimeSpan.FromSeconds(30));
        }
    }

    /// <summary>shutdown.exe has done its work but has not ended yet.</summary>
    private sealed class SlowActions : FakeSystemActions, ISystemActions
    {
        public readonly TaskCompletionSource Scheduled = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public readonly ManualResetEventSlim Answer = new();
        void ISystemActions.Shutdown(int delaySeconds)
        {
            Shutdown(delaySeconds);
            Scheduled.TrySetResult();
            Answer.Wait(TimeSpan.FromSeconds(30));
        }
    }

    private sealed class RefusingActions : FakeSystemActions, ISystemActions
    {
        void ISystemActions.Shutdown(int delaySeconds) => throw new InvalidOperationException("1190");
    }

    private sealed class InsomniacActions : FakeSystemActions, ISystemActions
    {
        void ISystemActions.Sleep() => throw new InvalidOperationException("non supportato");
    }
}

public class WindowsSystemStatsTests
{
    /// <summary>With the PC at 100 % one sample can take longer than the pause between two: they must not pile up on the threads of the bridge.</summary>
    [Fact]
    public async Task A_slow_sample_never_runs_twice_at_the_same_time()
    {
        int running = 0, most = 0, done = 0;
        using var stats = new WindowsSystemStats(() =>
        {
            most = Math.Max(most, Interlocked.Increment(ref running));
            Thread.Sleep(60);
            Interlocked.Decrement(ref running);
            Interlocked.Increment(ref done);
            return 1;
        }, TimeSpan.FromMilliseconds(5));
        for (var i = 0; i < 1000 && Volatile.Read(ref done) < 5; i++) await Task.Delay(10);
        Assert.True(done >= 5);
        Assert.Equal(1, most);
    }

    [Fact]
    public async Task Real_stats_report_ram_and_cpu_after_two_samples()
    {
        using var stats = new WindowsSystemStats();
        await Task.Delay(2500);
        var s = stats.Read();
        Assert.InRange(s.RamPercent, 1, 100);
        Assert.InRange(s.CpuPercent, 0, 100);
    }

    [Fact]
    public void First_read_already_has_ram()
    {
        using var stats = new WindowsSystemStats();
        Assert.InRange(stats.Read().RamPercent, 1, 100);
    }
}
