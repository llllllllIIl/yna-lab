using System.Collections.Concurrent;
using System.Security.Cryptography;

namespace YnaLab.Bridge.Chat;

public sealed record PermissionRequest(string Id, string ToolName, string Summary);

/// <summary>Random value Claude Code must send to the bridge's MCP endpoint; created at each start.</summary>
public sealed class McpSecret(string value)
{
    public const string Header = "X-YnaLab-Mcp";
    public string Value { get; } = value;

    public static McpSecret Create() => new(Convert.ToHexString(RandomNumberGenerator.GetBytes(24)));
}

/// <summary>
/// Holds Claude's permission requests until the phone answers. No phone attached, a timeout of
/// 120 s, cancellation or a dropped connection all mean "deny".
/// </summary>
public sealed class PermissionBroker(TimeProvider time)
{
    public static readonly TimeSpan Timeout = TimeSpan.FromSeconds(120);

    private readonly ConcurrentDictionary<string, TaskCompletionSource<bool>> _pending = new();
    private readonly Lock _lock = new();
    private Func<PermissionRequest, Task>? _sink;

    /// <summary>The phone connection running the current chat receives the requests while attached.</summary>
    public IDisposable Attach(Func<PermissionRequest, Task> sink)
    {
        lock (_lock) _sink = sink;
        return new Detach(this, sink);
    }

    public async Task<bool> RequestAsync(string toolName, string summary, CancellationToken ct)
    {
        Func<PermissionRequest, Task>? sink;
        lock (_lock) sink = _sink;
        if (sink is null) return false;

        var request = new PermissionRequest(Guid.NewGuid().ToString("N"), toolName, summary);
        var tcs = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        _pending[request.Id] = tcs;
        try
        {
            await sink(request);
            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            var timeout = Task.Delay(Timeout, time, timeoutCts.Token);
            var winner = await Task.WhenAny(tcs.Task, timeout);
            timeoutCts.Cancel();
            return winner == tcs.Task && tcs.Task.Result;
        }
        catch (Exception)
        {
            return false;
        }
        finally
        {
            _pending.TryRemove(request.Id, out _);
        }
    }

    public void Resolve(string id, bool allow)
    {
        if (_pending.TryGetValue(id, out var tcs)) tcs.TrySetResult(allow);
    }

    public void DenyAll()
    {
        foreach (var tcs in _pending.Values) tcs.TrySetResult(false);
    }

    private sealed class Detach(PermissionBroker broker, Func<PermissionRequest, Task> sink) : IDisposable
    {
        public void Dispose()
        {
            lock (broker._lock)
            {
                if (broker._sink == sink) broker._sink = null;
            }
            broker.DenyAll();
        }
    }
}
