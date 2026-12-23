using System.Text.Json;

namespace YnaLab.Bridge.Chats;

/// <summary>
/// A Claude that the bridge started to continue one chat. It stays while there are messages to answer, so a second
/// message goes to the same Claude and the file of the chat never has two writers; then it closes by itself.
/// </summary>
internal sealed class ChatRun(string chatId, IClaudeProcess process, Func<string, Task<bool>> hasArrived, TimeProvider time, ILogger log)
{
    private static readonly TimeSpan Look = TimeSpan.FromMilliseconds(500);

    /// <summary>After an answer, how long a message that is not in the file yet is waited for.</summary>
    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(30);

    /// <summary>A Claude told to close can still wait for work it left in the background; one that says nothing for this long is stuck.</summary>
    private static readonly TimeSpan LongestSilence = TimeSpan.FromMinutes(10);

    /// <summary>A long message goes in only when Claude reads, and on a busy PC it can take 12 seconds to start.</summary>
    private static readonly TimeSpan LongestTelling = TimeSpan.FromSeconds(30);

    private readonly SemaphoreSlim _input = new(1, 1);
    private readonly HashSet<string> _onTheWay = [];
    private bool _isClosing;

    public string ChatId => chatId;
    public int Pid => process.Pid;

    /// <summary>Completes when Claude has closed.</summary>
    public Task Ended { get; private set; } = Task.CompletedTask;

    public void Begin() => Ended = Task.Run(ReadAsync);

    /// <summary>False if this Claude is already closing: the message was not given to it.</summary>
    public async Task<bool> TrySendAsync(string messageId, string text, CancellationToken ct)
    {
        await _input.WaitAsync(ct);
        try
        {
            if (_isClosing) return false;
            var telling = process.WriteLineAsync(JsonSerializer.Serialize(new
            {
                type = "user",
                message = new { role = "user", content = text },
                parent_tool_use_id = (string?)null,
                uuid = messageId,
                origin = new { kind = "human" },
            }), CancellationToken.None);
            await telling.WaitAsync(LongestTelling, time);
            _onTheWay.Add(messageId);
            return true;
        }
        catch (TimeoutException)
        {
            log.LogWarning("A Claude that did not listen was stopped");
            process.Kill(); // or it could still read the message later, when the user has already sent it again
            _isClosing = true;
            return false;
        }
        catch (Exception e) when (e is IOException or InvalidOperationException)
        {
            _isClosing = true;
            return false;
        }
        finally
        {
            _input.Release();
        }
    }

    private async Task ReadAsync()
    {
        try
        {
            DateTimeOffset? answeredAt = null;
            var heardAt = time.GetUtcNow();
            var next = process.ReadLineAsync(CancellationToken.None);
            while (true)
            {
                await WaitAsync(next, answeredAt is null ? LongestSilence : Look);
                var now = time.GetUtcNow();
                if (next.IsCompleted)
                {
                    if (await next is not { } line) return;
                    heardAt = now;
                    answeredAt = KindOf(line) switch
                    {
                        "result" => now,
                        "assistant" or "user" => null, // it is at work again
                        _ => answeredAt,
                    };
                    next = process.ReadLineAsync(CancellationToken.None);
                }
                else if (_isClosing && now - heardAt >= LongestSilence)
                {
                    log.LogWarning("A Claude that was answering a chat did not close and was stopped");
                    process.Kill();
                    return;
                }
                if (answeredAt is { } since && !_isClosing && await CloseIfDoneAsync(now - since >= Patience)) answeredAt = null;
            }
        }
        catch (Exception e) when (e is IOException or ObjectDisposedException or InvalidOperationException)
        {
            log.LogInformation("The Claude that was answering a chat closed: {Reason}", e.Message);
        }
        finally
        {
            _isClosing = true;
            process.Dispose();
        }
    }

    private async Task WaitAsync(Task line, TimeSpan most)
    {
        try { await line.WaitAsync(most, time); }
        catch (TimeoutException) { }
    }

    private async Task<bool> CloseIfDoneAsync(bool anyway)
    {
        await _input.WaitAsync();
        try
        {
            foreach (var id in _onTheWay.ToList())
                if (await hasArrived(id)) _onTheWay.Remove(id);
            if (_onTheWay.Count > 0 && !anyway) return false;
            _isClosing = true;
            process.EndInput();
            return true;
        }
        finally
        {
            _input.Release();
        }
    }

    private static string? KindOf(string line)
    {
        try
        {
            using var json = JsonDocument.Parse(line);
            return json.RootElement.ValueKind == JsonValueKind.Object && json.RootElement.TryGetProperty("type", out var type) && type.ValueKind == JsonValueKind.String
                ? type.GetString() : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }
}
