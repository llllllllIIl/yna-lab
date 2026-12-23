using System.Text.Json;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Config;
using YnaLab.Bridge.Security;

namespace YnaLab.Bridge.Tests;

public sealed class ConfigStoreTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "ynalab-config", Guid.NewGuid().ToString("N"));
    private readonly FakeTimeProvider _time = new(new DateTimeOffset(2026, 12, 22, 9, 0, 0, TimeSpan.Zero));

    public ConfigStoreTests() => Directory.CreateDirectory(_dir);

    private string ConfigPath => Path.Combine(_dir, "config.json");
    private string BackupPath => ConfigPath + ".bak";

    private ConfigStore Open() => new(ConfigPath, _time);

    public void Dispose()
    {
        try { Directory.Delete(_dir, true); } catch { /* best effort */ }
    }

    /// <summary>Written by version 1.0.</summary>
    private const string OldFile = """
        {
          "tokens": [
            { "hash": "aa11", "deviceName": "iPhone", "createdAt": "2026-11-02T18:30:00+00:00" }
          ],
          "adMute": false,
          "eqGainsDb": [ 6, 5, 4, 2, 0, 0, 0, 0, 0, 0 ],
          "eqPreset": "bass"
        }
        """;

    [Fact]
    public void A_file_of_version_1_loads_unchanged_and_gets_an_id_that_stays()
    {
        File.WriteAllText(ConfigPath, OldFile);

        var config = Open().Load();

        Assert.Equal(new DeviceToken("aa11", "iPhone", new DateTimeOffset(2026, 11, 2, 18, 30, 0, TimeSpan.Zero)), config.Tokens.Single());
        Assert.False(config.AdMute);
        Assert.Equal("bass", config.EqPreset);
        Assert.True(Guid.TryParse(config.BridgeId, out _));
        Assert.Equal(config.BridgeId, Open().Load().BridgeId);
    }

    [Fact]
    public void A_missing_file_means_default_settings()
    {
        var config = Open().Load();

        Assert.Empty(config.Tokens);
        Assert.True(config.AdMute);
        Assert.NotNull(config.BridgeId);
    }

    [Theory]
    [InlineData("""{"tokens":[{"hash":"aa""")] // cut in half
    [InlineData("\0\0\0\0\0\0\0\0")]           // what a power cut leaves
    [InlineData("")]
    [InlineData("null")]
    public void A_damaged_file_never_costs_the_pairings(string damaged)
    {
        var token = new TokenStore(Open()).Issue("iPhone");
        var id = Open().Load().BridgeId;
        File.WriteAllText(ConfigPath, damaged);

        var store = Open();
        Assert.True(new TokenStore(store).Validate(token));
        Assert.Equal(id, store.Load().BridgeId);

        store.Update(c => c.AdMute = false);
        Assert.True(new TokenStore(Open()).Validate(token));
        Assert.Equal(damaged, File.ReadAllText(Directory.GetFiles(_dir, "config.corrupt-*.json").Single()));
    }

    [Fact]
    public void Without_a_good_copy_the_damaged_file_is_set_aside_and_never_written_over()
    {
        File.WriteAllText(ConfigPath, "{ damaged");
        File.WriteAllText(BackupPath, "{ damaged too");

        var store = Open();
        store.Update(c => c.AdMute = false);

        Assert.False(Open().Load().AdMute);
        Assert.Equal(["{ damaged", "{ damaged too"],
            Directory.GetFiles(_dir, "config.corrupt-*").Select(File.ReadAllText).Order());
    }

    [Fact]
    public void A_crash_between_the_two_steps_of_a_save_is_repaired_from_the_copy()
    {
        var token = new TokenStore(Open()).Issue("iPhone");
        File.Move(ConfigPath, BackupPath, overwrite: true);

        Assert.True(new TokenStore(Open()).Validate(token));
    }

    [Fact]
    public void A_file_in_use_is_reported_and_read_as_soon_as_it_is_free()
    {
        File.WriteAllText(ConfigPath, OldFile);
        var store = Open();

        using (new FileStream(ConfigPath, FileMode.Open, FileAccess.Read, FileShare.None))
        {
            Assert.Throws<ConfigUnavailableException>(() => store.Load());
            Assert.Throws<ConfigUnavailableException>(() => store.Update(c => c.AdMute = true));
        }

        Assert.Equal(OldFile, File.ReadAllText(ConfigPath));
        Assert.Equal("aa11", store.Load().Tokens.Single().Hash);
    }

    [Fact]
    public void Once_read_the_file_is_not_needed_any_more()
    {
        File.WriteAllText(ConfigPath, OldFile);
        var store = Open();
        store.Load();

        using (new FileStream(ConfigPath, FileMode.Open, FileAccess.Read, FileShare.None))
            Assert.Equal("aa11", store.Load().Tokens.Single().Hash);
    }

    [Fact]
    public void A_change_made_while_the_file_is_in_use_is_kept_and_saved_later()
    {
        File.WriteAllText(ConfigPath, OldFile);
        using var store = Open();
        store.Load();

        using (new FileStream(ConfigPath, FileMode.Open, FileAccess.Read, FileShare.None))
        {
            store.Update(c => c.EqPreset = "vocal");
            Assert.Equal("vocal", store.Load().EqPreset);
        }

        _time.Advance(ConfigStore.SaveDelay);
        Assert.Equal("vocal", Open().Load().EqPreset);
    }

    [Fact]
    public void What_Load_returns_is_a_copy()
    {
        var store = Open();
        store.Load().Tokens.Add(new DeviceToken("bb22", "x", DateTimeOffset.UnixEpoch));

        Assert.Empty(store.Load().Tokens);
    }

    [Fact]
    public void A_change_that_fails_changes_nothing()
    {
        var store = Open();

        Assert.Throws<InvalidOperationException>(() => store.Update(c =>
        {
            c.AdMute = false;
            throw new InvalidOperationException();
        }));

        Assert.True(store.Load().AdMute);
    }

    [Fact]
    public void Quick_changes_are_visible_at_once_and_saved_together()
    {
        using var store = Open();
        store.Load();
        var before = File.ReadAllText(ConfigPath);

        for (var i = 0; i < 50; i++) store.UpdateSoon(c => c.EqPreset = $"p{i}");

        Assert.Equal("p49", store.Load().EqPreset);
        Assert.Equal(before, File.ReadAllText(ConfigPath));
        _time.Advance(ConfigStore.SaveDelay);
        Assert.Equal("p49", Open().Load().EqPreset);
    }

    [Fact]
    public void Closing_the_program_saves_what_was_waiting()
    {
        using (var store = Open()) store.UpdateSoon(c => c.EqPreset = "treble");

        Assert.Equal("treble", Open().Load().EqPreset);
    }

    [Fact]
    public void Changes_from_many_threads_are_all_kept()
    {
        var store = Open();

        Parallel.For(0, 40, new ParallelOptions { MaxDegreeOfParallelism = 8 },
            i => store.Update(c => c.Tokens.Add(new DeviceToken($"h{i}", "x", DateTimeOffset.UnixEpoch))));

        Assert.Equal(40, Open().Load().Tokens.Select(t => t.Hash).Distinct().Count());
    }

    [Fact]
    public async Task Start_waits_a_moment_for_a_file_in_use()
    {
        File.WriteAllText(ConfigPath, OldFile);
        var store = Open();
        Task opening;
        using (new FileStream(ConfigPath, FileMode.Open, FileAccess.Read, FileShare.None))
        {
            opening = store.OpenAsync();
            Assert.False(opening.IsCompleted);
        }

        _time.Advance(TimeSpan.FromSeconds(1));
        await opening.WaitAsync(TimeSpan.FromSeconds(10));

        Assert.Equal("aa11", store.Load().Tokens.Single().Hash);
    }

    [Fact]
    public void A_problem_is_written_in_the_log_without_the_content()
    {
        File.WriteAllText(ConfigPath, """{"tokens":[{"hash":"secret-hash""");
        var log = new ListLogger<ConfigStore>();

        new ConfigStore(ConfigPath, _time, log).Load();

        Assert.Contains(log.Lines, l => l.Level == LogLevel.Error);
        Assert.DoesNotContain(log.Lines, l => l.Text.Contains("secret-hash"));
    }

    [Fact]
    public void The_file_stays_readable_json()
    {
        Open().Update(c => c.EqPreset = "flat");

        using var json = JsonDocument.Parse(File.ReadAllText(ConfigPath));
        Assert.Equal("flat", json.RootElement.GetProperty("eqPreset").GetString());
    }
}

/// <summary>Remembers what was logged.</summary>
public sealed class ListLogger<T> : ILogger<T>
{
    public List<(LogLevel Level, string Text)> Lines { get; } = [];

    public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
    public bool IsEnabled(LogLevel logLevel) => true;

    public void Log<TState>(LogLevel level, EventId id, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
    {
        lock (Lines) Lines.Add((level, formatter(state, exception) + (exception is null ? "" : " " + exception)));
    }
}
