using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using YnaLab.Bridge.Voice;

namespace YnaLab.Bridge.Tests.Voice;

/// <summary>A site with two small files. It can cut the line, ignore the ranges, send something else or wait.</summary>
internal sealed class PretendSite : HttpMessageHandler
{
    public static readonly byte[] One = [.. Enumerable.Range(0, 200_000).Select(i => (byte)(i * 7))];
    public static readonly byte[] Two = Encoding.UTF8.GetBytes("la seconda");
    public static readonly VoicePack Pack = new("prova", new Uri("https://voci.example/v1/"), [File("uno.bin", One), File("due.bin", Two)]);

    public List<(string Name, long? From)> Asked { get; } = [];
    public int? CutsAt { get; set; }
    public bool IgnoresRanges { get; set; }
    public bool SendsRubbish { get; set; }
    public TaskCompletionSource? Holds { get; set; }

    private static PackFile File(string name, byte[] bytes) => new(name, bytes.Length, Convert.ToHexStringLower(SHA256.HashData(bytes)));

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        var name = request.RequestUri!.Segments[^1];
        var from = request.Headers.Range?.Ranges.Single().From;
        lock (Asked) Asked.Add((name, from));
        if (Holds is { } held) await held.Task.WaitAsync(ct);
        var bytes = name == "uno.bin" ? One : Two;
        if (SendsRubbish) bytes = new byte[bytes.Length];
        var start = IgnoresRanges ? 0 : (int)(from ?? 0);
        var body = new MemoryStream(bytes[start..]);
        Stream stream = CutsAt is { } cut && body.Length > cut ? new MemoryStream(bytes[start..(start + cut)]) : body;
        CutsAt = null;
        var response = new HttpResponseMessage(start > 0 ? HttpStatusCode.PartialContent : HttpStatusCode.OK) { Content = new StreamContent(stream) };
        if (start > 0) response.Content.Headers.ContentRange = new ContentRangeHeaderValue(start, bytes.Length - 1, bytes.Length);
        return response;
    }
}

public sealed class VoiceStoreTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "ynalab-tests", Guid.NewGuid().ToString("N"));
    private readonly PretendSite _site = new();
    private long _free = long.MaxValue;

    private VoiceStore Open() => new(_root, PretendSite.Pack, new HttpClient(_site), TimeProvider.System, _ => _free, NullLogger<VoiceStore>.Instance);

    public void Dispose()
    {
        try { Directory.Delete(_root, true); } catch (DirectoryNotFoundException) { }
    }

    private static Task EndAsync(VoiceStore store) => Eventually.TrueAsync(() => store.Now.State != "downloading");

    [Fact]
    public async Task It_downloads_once_and_remembers()
    {
        var store = Open();
        Assert.Equal(new VoiceInstall("missing", 0, 200_010, null), store.Now);
        await Task.WhenAll(store.InstallAsync(), store.InstallAsync());
        await EndAsync(store);
        Assert.Equal(new VoiceInstall("installed", 200_010, 200_010, null), store.Now);
        await store.InstallAsync();
        Assert.Equal(2, _site.Asked.Count);
        Assert.True(Open().IsInstalled);
        Assert.Equal(PretendSite.One, File.ReadAllBytes(Path.Combine(store.Folder, "uno.bin")));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task A_cut_line_goes_on_by_itself(bool ignoresRanges)
    {
        (_site.CutsAt, _site.IgnoresRanges) = (70_000, ignoresRanges);
        var store = Open();
        await store.InstallAsync();
        await EndAsync(store);
        Assert.Equal("installed", store.Now.State);
        Assert.Equal([("uno.bin", null), ("uno.bin", 70_000), ("due.bin", null)], _site.Asked);
    }

    [Fact]
    public async Task Wrong_files_are_never_taken_as_good()
    {
        _site.SendsRubbish = true;
        var store = Open();
        await store.InstallAsync();
        await EndAsync(store);
        Assert.Equal("failed", store.Now.State);
        Assert.Equal("I file arrivati non sono quelli giusti. Riprova più tardi.", store.Now.Error);
        Assert.False(File.Exists(Path.Combine(store.Folder, "uno.bin")));
        _site.SendsRubbish = false;
        await store.InstallAsync();
        await EndAsync(store);
        Assert.Equal("installed", store.Now.State);
    }

    [Fact]
    public async Task A_file_damaged_later_does_not_count()
    {
        var store = Open();
        await store.InstallAsync();
        await EndAsync(store);
        File.WriteAllBytes(Path.Combine(store.Folder, "due.bin"), [1, 2]);
        Assert.Equal("missing", store.Now.State);
    }

    [Fact]
    public async Task Without_room_on_the_disk_nothing_starts()
    {
        _free = VoiceStore.Margin;
        var store = Open();
        await store.InstallAsync();
        await EndAsync(store);
        Assert.StartsWith("Sul disco del PC non c'è abbastanza spazio", store.Now.Error);
        Assert.Empty(_site.Asked);
    }

    [Fact]
    public async Task Removing_stops_the_download_and_leaves_nothing()
    {
        _site.Holds = new();
        var store = Open();
        await store.InstallAsync();
        await Eventually.TrueAsync(() => _site.Asked.Count == 1);
        var released = false;
        await store.RemoveAsync(() => released = true);
        Assert.True(released);
        Assert.Equal("missing", store.Now.State);
        Assert.False(Directory.Exists(_root));
    }

    [Fact]
    public async Task The_files_already_on_the_disk_are_not_downloaded_again()
    {
        var store = Open();
        Directory.CreateDirectory(store.Folder);
        File.WriteAllBytes(Path.Combine(store.Folder, "uno.bin"), PretendSite.One);
        File.WriteAllBytes(Path.Combine(store.Folder, "due.bin"), PretendSite.Two);
        await store.InstallAsync();
        await EndAsync(store);
        Assert.Equal("installed", store.Now.State);
        Assert.Empty(_site.Asked);
    }
}

public sealed class VoiceRouteTests : IDisposable
{
    private readonly PretendEngine _engine = new();
    private readonly PretendSite _site = new();
    private readonly TestApp _app;
    private readonly HttpClient _phone;

    public VoiceRouteTests()
    {
        _app = new TestApp(s =>
        {
            s.AddSingleton(PretendSite.Pack);
            s.AddSingleton(sp => new VoiceStore(Path.Combine(sp.GetRequiredService<BridgeOptions>().DataDir, "voices"), PretendSite.Pack, new HttpClient(_site),
                TimeProvider.System, _ => long.MaxValue, NullLogger<VoiceStore>.Instance));
            s.AddSingleton<Func<IVoiceChild>>(() => new PretendChild(_engine));
        });
        _phone = _app.CreateAuthorizedClient();
    }

    public void Dispose() => _app.Dispose();

    private async Task InstallAsync()
    {
        Assert.Equal(HttpStatusCode.Accepted, (await _phone.PostAsync("/voices/install", null)).StatusCode);
        await Eventually.TrueAsync(() => _app.Services.GetRequiredService<VoiceStore>().IsInstalled);
    }

    [Fact]
    public async Task The_list_says_what_there_is()
    {
        var list = await _phone.GetFromJsonAsync<JsonElement>("/voices");
        Assert.Equal("missing", list.GetProperty("install").GetProperty("state").GetString());
        Assert.Equal(200_010, list.GetProperty("install").GetProperty("total").GetInt64());
        Assert.Equal(10, list.GetProperty("voices").GetArrayLength());
        Assert.Equal(HttpStatusCode.Conflict, (await _phone.GetAsync("/voices/F1/sample")).StatusCode);
        await InstallAsync();
        list = await _phone.GetFromJsonAsync<JsonElement>("/voices");
        Assert.True(list.GetProperty("voices")[0].GetProperty("installed").GetBoolean());
        Assert.Equal("F1", list.GetProperty("voices")[0].GetProperty("id").GetString());
    }

    [Fact]
    public async Task A_sample_is_made_once()
    {
        await InstallAsync();
        var first = await _phone.GetByteArrayAsync("/voices/M2/sample");
        Assert.Equal("RIFF"u8.ToArray(), first[..4]);
        Assert.Contains("due impegni", Encoding.UTF8.GetString(first));
        Assert.Equal(first, await _phone.GetByteArrayAsync("/voices/M2/sample"));
        Assert.Equal(6, Assert.Single(_engine.Said).Voice);
        foreach (var id in new[] { "X9", "f1", "..%2F..%2Fconfig" })
            Assert.Equal(HttpStatusCode.NotFound, (await _phone.GetAsync($"/voices/{id}/sample")).StatusCode);
    }

    [Fact]
    public async Task Sentences_are_quick_at_first_and_fine_when_there_is_time()
    {
        var speaker = _app.Services.GetRequiredService<ISpeaker>();
        Assert.Null(await speaker.SpeakAsync("ciao", "F1", default));
        await InstallAsync();
        await speaker.WarmAsync("F1", default);
        await speaker.SpeakAsync(new string('a', 44_100 * 2 * 4), "F1", default); // four seconds
        await speaker.SpeakAsync("Sono le 9:41", "F1", default);
        Assert.Null(await speaker.SpeakAsync("ciao", "nessuna", default));
        Assert.Null(await speaker.SpeakAsync("error", "F1", default));
        Assert.Equal([PcSpeaker.Quick, PcSpeaker.Fine, PcSpeaker.Fine], _engine.Said.Select(s => s.Steps));
        Assert.Equal("Sono le nove e quarantuno", _engine.Said[1].Text);
    }

    [Fact]
    public async Task Removing_while_it_speaks_leaves_the_phone_with_its_own_voice()
    {
        await InstallAsync();
        var speaker = _app.Services.GetRequiredService<ISpeaker>();
        await speaker.WarmAsync("F1", default);
        var speaking = speaker.SpeakAsync("hang", "F1", default);
        await Eventually.TrueAsync(() => _engine.Said.Count == 1);
        Assert.Equal(HttpStatusCode.NoContent, (await _phone.DeleteAsync("/voices")).StatusCode);
        _engine.Go.Release();
        Assert.Null(await speaking);
        Assert.Null(await speaker.SpeakAsync("ciao", "F1", default));
        Assert.Equal("missing", (await _phone.GetFromJsonAsync<JsonElement>("/voices")).GetProperty("install").GetProperty("state").GetString());
    }
}
