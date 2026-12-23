using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using YnaLab.Bridge.Security;
using YnaLab.Bridge.SystemInfo;

namespace YnaLab.Bridge.Tests;

/// <summary>Bridge hosted in memory, with its data in a throwaway folder.</summary>
public sealed class TestApp : WebApplicationFactory<Program>
{
    public string Root { get; }
    private readonly bool _isOwnRoot;
    private readonly Action<IServiceCollection>? _services;
    private readonly IPAddress _remoteIp;

    /// <param name="root">A folder that outlives this app, to try a restart.</param>
    public TestApp(Action<IServiceCollection>? services = null, IPAddress? remoteIp = null, string? root = null)
    {
        _isOwnRoot = root is null;
        Root = root ?? Path.Combine(Path.GetTempPath(), "ynalab-tests", Guid.NewGuid().ToString("N"));
        _services = services;
        _remoteIp = remoteIp ?? IPAddress.Loopback;
        Directory.CreateDirectory(Root);
    }

    public BridgeOptions Options => Services.GetRequiredService<BridgeOptions>();

    /// <summary>Pairs through the real endpoint and returns the token.</summary>
    public async Task<string> PairAsync()
    {
        var code = Services.GetRequiredService<PairingService>().CurrentCode;
        var res = await CreateClient().PostAsJsonAsync("/pair", new { code, deviceName = "test" });
        res.EnsureSuccessStatusCode();
        return (await res.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("token").GetString()!;
    }

    public HttpClient CreateAuthorizedClient()
    {
        var token = PairAsync().GetAwaiter().GetResult();
        var client = CreateClient();
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token);
        return client;
    }

    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.UseEnvironment("Testing");
        builder.ConfigureTestServices(s =>
        {
            s.AddSingleton(new BridgeOptions
            {
                DataDir = Path.Combine(Root, "data"),
                WorkspaceDir = Path.Combine(Root, "workspace"),
                ClaudeProjectsDir = Path.Combine(Root, "claude-projects"),
                ClaudeSessionsDir = Path.Combine(Root, "claude-sessions"),
                ClaudePath = Path.Combine(Root, "no-claude.exe"), // a test never starts the real one
            });
            s.AddSingleton<IStartupFilter>(new RemoteIpFilter(_remoteIp));
            s.AddSingleton<ISystemStats>(new FakeSystemStats(new StatsSnapshot(0, 0, null))); // the real one is heavy, and a test has no use for it
            _services?.Invoke(s);
        });
    }

    protected override void Dispose(bool disposing)
    {
        base.Dispose(disposing);
        if (!_isOwnRoot) return;
        try { Directory.Delete(Root, true); } catch { /* best effort */ }
    }

    /// <summary>TestServer leaves RemoteIpAddress empty; Kestrel always sets it.</summary>
    private sealed class RemoteIpFilter(IPAddress ip) : IStartupFilter
    {
        public Action<IApplicationBuilder> Configure(Action<IApplicationBuilder> next) => app =>
        {
            app.Use((ctx, n) => { ctx.Connection.RemoteIpAddress = ip; return n(ctx); });
            next(app);
        };
    }
}
