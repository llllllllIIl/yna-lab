using System.Net;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Tests;

public class PermissionTests
{
    private static readonly JsonElement Input = JsonDocument.Parse("""{"command":"shutdown /s /t 300"}""").RootElement;

    [Fact]
    public async Task Allow_returns_allow_with_input()
    {
        var broker = new PermissionBroker(TimeProvider.System);
        PermissionRequest? seen = null;
        using var _ = broker.Attach(req => { seen = req; broker.Resolve(req.Id, true); return Task.CompletedTask; });

        var json = await ApprovalTool.Approve("Bash", Input, "t1", broker, CancellationToken.None);

        var doc = JsonDocument.Parse(json).RootElement;
        Assert.Equal("allow", doc.GetProperty("behavior").GetString());
        Assert.Equal("shutdown /s /t 300", doc.GetProperty("updatedInput").GetProperty("command").GetString());
        Assert.Equal(new PermissionRequest(seen!.Id, "Bash", "shutdown /s /t 300"), seen);
    }

    [Theory]
    [InlineData("Write", """{"file_path":"C:\\a.txt","content":"uno\ndue"}""", "Write\nfile_path: C:\\a.txt\ncontent: uno\ndue")]
    [InlineData("WebFetch", """{"url":"https://example.com/a"}""", "WebFetch\nurl: https://example.com/a")]
    public async Task Phone_sees_every_field_before_answering(string tool, string input, string expected)
    {
        var broker = new PermissionBroker(TimeProvider.System);
        PermissionRequest? seen = null;
        using var _ = broker.Attach(req => { seen = req; broker.Resolve(req.Id, false); return Task.CompletedTask; });

        await ApprovalTool.Approve(tool, JsonDocument.Parse(input).RootElement, null, broker, CancellationToken.None);

        Assert.Equal(expected, seen!.Summary);
    }

    [Fact]
    public async Task Deny_returns_italian_message()
    {
        var broker = new PermissionBroker(TimeProvider.System);
        using var _ = broker.Attach(req => { broker.Resolve(req.Id, false); return Task.CompletedTask; });

        var doc = JsonDocument.Parse(await ApprovalTool.Approve("Bash", Input, null, broker, CancellationToken.None)).RootElement;

        Assert.Equal("deny", doc.GetProperty("behavior").GetString());
        Assert.Equal("Negato dall'utente sul telefono", doc.GetProperty("message").GetString());
    }

    [Fact]
    public async Task Timeout_denies()
    {
        var time = new FakeTimeProvider();
        var broker = new PermissionBroker(time);
        using var _ = broker.Attach(_ => Task.CompletedTask);

        var pending = broker.RequestAsync("Bash", "x", CancellationToken.None);
        await Task.Delay(50);
        Assert.False(pending.IsCompleted);
        time.Advance(TimeSpan.FromSeconds(121));

        Assert.False(await pending.WaitAsync(TimeSpan.FromSeconds(5)));
    }

    [Fact]
    public async Task No_phone_connected_denies_immediately()
    {
        var broker = new PermissionBroker(TimeProvider.System);
        Assert.False(await broker.RequestAsync("Bash", "x", CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(1)));
    }

    [Fact]
    public async Task Phone_response_over_websocket_allows()
    {
        bool? result = null;
        PermissionBroker? broker = null;
        var runner = new FakeRunner
        {
            Behavior = async (_, emit, ct) =>
            {
                result = await broker!.RequestAsync("Write", @"C:\prova.txt", ct);
                await emit(new Finished("s1", false));
            },
        };
        using var app = new TestApp(s => s.AddSingleton<IClaudeRunner>(runner));
        broker = app.Services.GetRequiredService<PermissionBroker>();
        await using var ws = await WsClient.ConnectAsync(app, "/ws/chat");

        await ws.SendAsync(new { type = "user_message", text = "crea un file" });
        var req = await ws.ReceiveTypeAsync("permission_request");
        Assert.Equal("Write", req.GetProperty("toolName").GetString());
        Assert.Equal(@"C:\prova.txt", req.GetProperty("summary").GetString());
        await ws.SendAsync(new { type = "permission_response", id = req.GetProperty("id").GetString(), allow = true });
        await ws.ReceiveTypeAsync("done");

        Assert.True(result);
    }

    [Fact]
    public async Task Another_socket_that_closes_does_not_answer_for_the_user()
    {
        bool? result = null;
        PermissionBroker? broker = null;
        var runner = new FakeRunner
        {
            Behavior = async (_, emit, ct) =>
            {
                result = await broker!.RequestAsync("Bash", "x", ct);
                await emit(new Finished("s1", false));
            },
        };
        using var app = new TestApp(s => s.AddSingleton<IClaudeRunner>(runner));
        broker = app.Services.GetRequiredService<PermissionBroker>();
        var old = await WsClient.ConnectAsync(app, "/ws/chat");
        await using var ws = await WsClient.ConnectAsync(app, "/ws/chat");
        await ws.SendAsync(new { type = "user_message", text = "x" });
        var request = await ws.ReceiveTypeAsync("permission_request");
        await old.Socket.CloseAsync(System.Net.WebSockets.WebSocketCloseStatus.NormalClosure, "bye", CancellationToken.None);

        await ws.SendAsync(new { type = "permission_response", id = request.GetProperty("id").GetString(), allow = true });
        await ws.ReceiveTypeAsync("done");
        Assert.True(result);
    }

    [Fact]
    public async Task Socket_close_denies_pending()
    {
        var outcome = new TaskCompletionSource<bool>();
        PermissionBroker? broker = null;
        var runner = new FakeRunner
        {
            Behavior = async (_, _, _) => outcome.SetResult(await broker!.RequestAsync("Bash", "x", CancellationToken.None)),
        };
        using var app = new TestApp(s => s.AddSingleton<IClaudeRunner>(runner));
        broker = app.Services.GetRequiredService<PermissionBroker>();
        var ws = await WsClient.ConnectAsync(app, "/ws/chat");

        await ws.SendAsync(new { type = "user_message", text = "x" });
        await ws.ReceiveTypeAsync("permission_request");
        await ws.Socket.CloseAsync(System.Net.WebSockets.WebSocketCloseStatus.NormalClosure, "bye", CancellationToken.None);

        Assert.False(await outcome.Task.WaitAsync(TimeSpan.FromSeconds(5)));
    }

    [Fact]
    public async Task Mcp_endpoint_rejects_missing_secret()
    {
        using var app = new TestApp();
        var res = await app.CreateClient().PostAsync("/mcp", new StringContent("{}"));
        Assert.Equal(HttpStatusCode.Forbidden, res.StatusCode);
    }

    [Fact]
    public async Task Mcp_endpoint_rejects_lan_even_with_secret()
    {
        using var app = new TestApp(remoteIp: IPAddress.Parse("192.168.1.30"));
        var client = app.CreateClient();
        client.DefaultRequestHeaders.Add(McpSecret.Header, app.Services.GetRequiredService<McpSecret>().Value);
        var res = await client.PostAsync("/mcp", new StringContent("{}"));
        Assert.Equal(HttpStatusCode.Forbidden, res.StatusCode);
    }

    [Fact]
    public async Task Mcp_endpoint_with_secret_answers_initialize()
    {
        using var app = new TestApp();
        var client = app.CreateClient();
        client.DefaultRequestHeaders.Add(McpSecret.Header, app.Services.GetRequiredService<McpSecret>().Value);
        client.DefaultRequestHeaders.Add("Accept", "application/json, text/event-stream");
        var init = """{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}""";

        var res = await client.PostAsync("/mcp", new StringContent(init, System.Text.Encoding.UTF8, "application/json"));

        Assert.Equal(HttpStatusCode.OK, res.StatusCode);
        Assert.Contains("serverInfo", await res.Content.ReadAsStringAsync());
    }

    [Fact]
    public async Task Mcp_endpoint_lists_the_approve_tool()
    {
        using var app = new TestApp();
        var client = app.CreateClient();
        client.DefaultRequestHeaders.Add(McpSecret.Header, app.Services.GetRequiredService<McpSecret>().Value);
        client.DefaultRequestHeaders.Add("Accept", "application/json, text/event-stream");
        var list = """{"jsonrpc":"2.0","id":2,"method":"tools/list"}""";

        var res = await client.PostAsync("/mcp", new StringContent(list, System.Text.Encoding.UTF8, "application/json"));

        var body = await res.Content.ReadAsStringAsync();
        Assert.Contains("\"name\":\"approve\"", body);
        Assert.Contains("\"name\":\"screenshot\"", body);
        Assert.Contains("\"name\":\"phone_screenshot\"", body);
    }

    [Fact]
    public void Runner_args_route_permissions_to_bridge()
    {
        var options = new BridgeOptions { Port = 9999 };
        var runner = new ClaudeRunner(options, new McpSecret("s3cr3t"), NullLogger<ClaudeRunner>.Instance);

        var args = runner.BuildArgs(new ClaudeRun("p", null, "C:\\w")).ToList();

        Assert.Equal("mcp__ynalab__approve", args[args.IndexOf("--permission-prompt-tool") + 1]);
        var config = JsonDocument.Parse(args[args.IndexOf("--mcp-config") + 1]).RootElement.GetProperty("mcpServers").GetProperty("ynalab");
        Assert.Equal("http", config.GetProperty("type").GetString());
        Assert.Equal("http://127.0.0.1:9999/mcp", config.GetProperty("url").GetString());
        Assert.Equal("s3cr3t", config.GetProperty("headers").GetProperty(McpSecret.Header).GetString());
    }
}
