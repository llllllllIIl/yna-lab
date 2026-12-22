using System.IO.Compression;
using System.Net;
using System.Net.Http.Headers;
using System.Text;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Diagnostics;

namespace YnaLab.Bridge.Tests;

public class PhoneLogTests
{
    private const string Line = """{"t":"2026-12-22T09:41:00Z","level":"info","area":"net","msg":"online"}""" + "\n";
    private readonly FakeTimeProvider _time = new(new DateTimeOffset(2026, 12, 22, 9, 41, 0, TimeSpan.Zero));

    private TestApp Create() => new(s => s.AddSingleton<TimeProvider>(_time));

    private static string[] Files(TestApp app)
    {
        var folder = Path.Combine(app.Options.LogDir, "phone");
        return Directory.Exists(folder) ? [.. Directory.GetFiles(folder).Order()] : [];
    }

    private static ByteArrayContent Gzip(byte[] content)
    {
        using var packed = new MemoryStream();
        using (var gzip = new GZipStream(packed, CompressionLevel.Fastest)) gzip.Write(content);
        var body = new ByteArrayContent(packed.ToArray());
        body.Headers.ContentEncoding.Add("gzip");
        return body;
    }

    [Fact]
    public async Task Needs_a_paired_phone()
    {
        using var app = Create();
        Assert.Equal(HttpStatusCode.Unauthorized, (await app.CreateClient().PostAsync("/diagnostics/phone", new StringContent(Line))).StatusCode);
        Assert.Empty(Files(app));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Log_is_stored_as_it_was_written(bool gzip)
    {
        using var app = Create();
        HttpContent body = gzip ? Gzip(Encoding.UTF8.GetBytes(Line)) : new StringContent(Line);

        Assert.Equal(HttpStatusCode.NoContent, (await app.CreateAuthorizedClient().PostAsync("/diagnostics/phone", body)).StatusCode);

        Assert.Equal(Line, File.ReadAllText(Files(app).Single()));
        Assert.EndsWith(".jsonl", Files(app).Single());
    }

    [Fact]
    public async Task Two_logs_in_the_same_second_are_both_kept()
    {
        using var app = Create();
        var client = app.CreateAuthorizedClient();
        await client.PostAsync("/diagnostics/phone", new StringContent("a"));
        await client.PostAsync("/diagnostics/phone", new StringContent("b"));

        Assert.Equal(["a", "b"], Files(app).Select(File.ReadAllText).Order());
    }

    [Fact]
    public async Task Only_the_last_twenty_are_kept()
    {
        using var app = Create();
        var client = app.CreateAuthorizedClient();
        for (var i = 0; i < 23; i++)
        {
            await client.PostAsync("/diagnostics/phone", new StringContent($"{i}"));
            _time.Advance(TimeSpan.FromMinutes(1));
        }

        Assert.Equal(Enumerable.Range(3, 20).Select(i => $"{i}"), Files(app).Select(File.ReadAllText));
    }

    [Fact]
    public async Task An_old_log_open_in_another_program_does_not_refuse_the_new_one()
    {
        using var app = Create();
        var client = app.CreateAuthorizedClient();
        for (var i = 0; i < 20; i++)
        {
            await client.PostAsync("/diagnostics/phone", new StringContent($"{i}"));
            _time.Advance(TimeSpan.FromMinutes(1));
        }

        using (File.OpenRead(Files(app)[0]))
            Assert.Equal(HttpStatusCode.NoContent, (await client.PostAsync("/diagnostics/phone", new StringContent("20"))).StatusCode);

        _time.Advance(TimeSpan.FromMinutes(1));
        await client.PostAsync("/diagnostics/phone", new StringContent("21"));
        Assert.Equal(Enumerable.Range(2, 20).Select(i => $"{i}"), Files(app).Select(File.ReadAllText));
    }

    [Fact]
    public async Task Two_megabytes_pass_and_one_byte_more_does_not()
    {
        using var app = Create();
        var client = app.CreateAuthorizedClient();
        Assert.Equal(HttpStatusCode.NoContent,
            (await client.PostAsync("/diagnostics/phone", new ByteArrayContent(new byte[PhoneLogStore.MaxBytes]))).StatusCode);

        Assert.Equal(HttpStatusCode.RequestEntityTooLarge,
            (await client.PostAsync("/diagnostics/phone", new ByteArrayContent(new byte[PhoneLogStore.MaxBytes + 1]))).StatusCode);
        Assert.Single(Files(app));
    }

    [Fact]
    public async Task A_small_body_that_unpacks_to_a_huge_one_is_refused()
    {
        using var app = Create();
        var bomb = Gzip(new byte[PhoneLogStore.MaxBytes + 1]);

        Assert.Equal(HttpStatusCode.RequestEntityTooLarge,
            (await app.CreateAuthorizedClient().PostAsync("/diagnostics/phone", bomb)).StatusCode);
        Assert.Empty(Files(app));
    }

    [Fact]
    public async Task A_body_without_a_declared_length_is_measured_while_it_arrives()
    {
        using var app = Create();
        var client = app.CreateAuthorizedClient();
        var request = new HttpRequestMessage(HttpMethod.Post, "/diagnostics/phone")
        {
            Content = new StreamContent(new UnknownLength(new byte[PhoneLogStore.MaxBytes + 1])),
        };

        Assert.Equal(HttpStatusCode.RequestEntityTooLarge, (await client.SendAsync(request)).StatusCode);
        Assert.Empty(Files(app));
    }

    [Fact]
    public async Task Damaged_or_unknown_compression_is_refused()
    {
        using var app = Create();
        var client = app.CreateAuthorizedClient();

        var damaged = new StringContent("not gzip");
        damaged.Headers.ContentEncoding.Add("gzip");
        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsync("/diagnostics/phone", damaged)).StatusCode);

        var unknown = new StringContent("x");
        unknown.Headers.ContentEncoding.Add("br");
        Assert.Equal(HttpStatusCode.UnsupportedMediaType, (await client.PostAsync("/diagnostics/phone", unknown)).StatusCode);
        Assert.Empty(Files(app));
    }

    private sealed class UnknownLength(byte[] content) : MemoryStream(content)
    {
        public override bool CanSeek => false;
    }
}

public sealed class BridgeLogTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "ynalab-log", Guid.NewGuid().ToString("N"));
    private readonly FakeTimeProvider _time = new(new DateTimeOffset(2026, 12, 22, 9, 0, 0, TimeSpan.Zero));

    public void Dispose()
    {
        try { Directory.Delete(_dir, true); } catch { /* best effort */ }
    }

    private FileLoggerProvider Create(long maxBytes = FileLoggerProvider.DefaultMaxBytes) => new(_dir, _time, maxBytes);
    private string Text(string file = "bridge.log") => File.ReadAllText(Path.Combine(_dir, file));
    private int Count(string text) => Text().Split(text).Length - 1;

    [Fact]
    public void Lines_have_time_level_and_source()
    {
        using var provider = Create();
        provider.CreateLogger("YnaLab.Test").LogInformation("Ready on {Port}", 8765);

        Assert.Matches(@"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d Information YnaLab.Test: Ready on 8765\r?\n$", Text());
    }

    [Fact]
    public void Tokens_never_reach_the_file()
    {
        using var provider = Create();
        var log = provider.CreateLogger("YnaLab.Test");

        log.LogWarning("GET /ws/events?token=S3cr3t-Tok_en&since=812 closed");
        log.LogWarning("Authorization: Bearer S3cr3t-Tok_en");
        log.LogWarning(new InvalidOperationException("ws://192.168.1.20:8765/ws/call?a=1&TOKEN=S3cr3t-Tok_en"), "Call");
        log.LogWarning("{Json}", """{"token":"S3cr3t-Tok_en","headers":{"X-YnaLab-Mcp":"S3cr3t-Tok_en"}}""");
        log.LogWarning("ynalab://pair?v=1&code=048291&p=8765");

        Assert.DoesNotContain("S3cr3t", Text());
        Assert.DoesNotContain("Tok_en", Text());
        Assert.DoesNotContain("048291", Text());
        Assert.Contains("&since=812 closed", Text());
    }

    [Fact]
    public void The_same_error_again_and_again_is_one_line_and_a_count()
    {
        using var provider = Create();
        var log = provider.CreateLogger("YnaLab.Test");
        var other = provider.CreateLogger("YnaLab.Other");

        for (var i = 0; i < 100; i++)
        {
            log.LogError(new IOException("disk"), "Not saved");
            other.LogWarning("Something else"); // errors that take turns are collapsed too
            _time.Advance(TimeSpan.FromSeconds(1));
        }
        Assert.Equal(1, Count("Not saved"));
        Assert.Equal(1, Count("Something else"));

        _time.Advance(FileLoggerProvider.RepeatWindow);
        log.LogInformation("Later");

        Assert.Contains("Repeated 99 more times: YnaLab.Test: Not saved", Text());
        Assert.Contains("Repeated 99 more times: YnaLab.Other: Something else", Text());

        log.LogError(new IOException("disk"), "Not saved");
        Assert.Equal(2, Count("IOException"));
    }

    [Fact]
    public void Different_errors_and_normal_lines_are_all_written()
    {
        using var provider = Create();
        var log = provider.CreateLogger("YnaLab.Test");
        log.LogError(new IOException("disk"), "Not saved");
        log.LogError(new IOException("network"), "Not saved");
        log.LogInformation("Phone connected");
        log.LogInformation("Phone connected");

        Assert.Equal(2, Count("Not saved"));
        Assert.Equal(2, Count("Phone connected"));
    }

    [Fact]
    public void Counts_are_written_when_the_program_closes()
    {
        using (var provider = Create())
        {
            var log = provider.CreateLogger("YnaLab.Test");
            for (var i = 0; i < 3; i++) log.LogWarning("Again");
        }

        Assert.Contains("Repeated 2 more times", Text());
    }

    [Fact]
    public void Old_files_are_turned_over_and_the_oldest_disappears()
    {
        using var provider = Create(maxBytes: 1000);
        var log = provider.CreateLogger("YnaLab.Test");
        for (var i = 0; i < 100; i++) log.LogInformation("Line {Number} {Padding}", i, new string('x', 50));

        Assert.Equal(["bridge.1.log", "bridge.2.log", "bridge.log"], Directory.GetFiles(_dir).Select(Path.GetFileName).Order());
        Assert.All(Directory.GetFiles(_dir), f => Assert.InRange(new FileInfo(f).Length, 1, 1000));
        Assert.Contains("Line 99 ", Text());
        Assert.DoesNotContain("Line 0 ", Text("bridge.2.log"));
    }

    [Fact]
    public void A_file_in_use_loses_a_line_but_never_stops_the_program()
    {
        using var provider = Create();
        var log = provider.CreateLogger("YnaLab.Test");
        log.LogInformation("Before");
        using (new FileStream(Path.Combine(_dir, "bridge.log"), FileMode.Open, FileAccess.Read, FileShare.None)) log.LogInformation("During");
        log.LogInformation("After");

        Assert.Contains("After", Text());
    }

    [Fact]
    public void Microsoft_speaks_only_when_something_is_wrong()
    {
        using var provider = Create();
        var log = provider.CreateLogger("Microsoft.AspNetCore.Hosting");
        Assert.False(log.IsEnabled(LogLevel.Information));
        Assert.True(log.IsEnabled(LogLevel.Warning));
    }
}
