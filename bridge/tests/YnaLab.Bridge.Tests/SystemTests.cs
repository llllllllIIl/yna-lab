using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using YnaLab.Bridge.SystemInfo;

namespace YnaLab.Bridge.Tests;

public sealed class FakeSystemActions : ISystemActions
{
    public int Locks, Cancels, Sleeps;
    public int? ShutdownSeconds;
    public void Lock() => Locks++;
    public void Shutdown(int delaySeconds) => ShutdownSeconds = delaySeconds;
    public void CancelShutdown() => Cancels++;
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

    [Fact]
    public async Task Cancel_shutdown_clears_shutdownAt()
    {
        var (app, actions) = Create();
        using var _app = app;
        var client = app.CreateAuthorizedClient();
        await client.PostAsJsonAsync("/actions/shutdown", new { delayMinutes = 5 });

        var res = await client.PostAsync("/actions/cancel-shutdown", null);

        Assert.Equal(HttpStatusCode.NoContent, res.StatusCode);
        Assert.Equal(1, actions.Cancels);
        var s = await client.GetFromJsonAsync<JsonElement>("/status");
        Assert.Equal(JsonValueKind.Null, s.GetProperty("shutdownAt").ValueKind);
    }

    [Fact]
    public async Task Lock_and_sleep_call_actions()
    {
        var (app, actions) = Create();
        using var _app = app;
        var client = app.CreateAuthorizedClient();
        Assert.Equal(HttpStatusCode.NoContent, (await client.PostAsync("/actions/lock", null)).StatusCode);
        Assert.Equal(HttpStatusCode.NoContent, (await client.PostAsync("/actions/sleep", null)).StatusCode);
        Assert.Equal(1, actions.Locks);
        Assert.Equal(1, actions.Sleeps);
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
