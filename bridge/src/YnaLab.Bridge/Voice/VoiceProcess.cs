using System.Buffers.Binary;
using System.Diagnostics;
using System.Text;
using System.Text.Json;

namespace YnaLab.Bridge.Voice;

/// <summary>The worker seen from the bridge. Dispose ends it at once.</summary>
internal interface IVoiceChild : IDisposable
{
    Stream Input { get; }
    Stream Output { get; }
}

/// <summary>The voice cannot speak now.</summary>
internal sealed class VoiceException(string message, Exception? inner = null) : Exception(message, inner);

/// <summary>
/// Starts the worker when somebody wants to speak, gives it one sentence at a time and ends it after some quiet minutes.
/// </summary>
internal sealed class VoiceProcess(Func<IVoiceChild> start, TimeProvider time, ILogger<VoiceProcess> log) : IDisposable
{
    /// <summary>The model takes 350 MB: not worth keeping when nobody is on the phone.</summary>
    public static readonly TimeSpan Quiet = TimeSpan.FromMinutes(5);

    /// <summary>A worker that takes longer than this for a sentence is stuck.</summary>
    public static readonly TimeSpan Patience = TimeSpan.FromSeconds(20);

    /// <summary>After two failures in a row it is not started again for this long: every sentence would wait for nothing.</summary>
    public static readonly TimeSpan Rest = TimeSpan.FromMinutes(1);

    private const int LongestSound = 64 * 1024 * 1024;

    private readonly SemaphoreSlim _turn = new(1, 1);
    private IVoiceChild? _child;
    private ITimer? _bedtime;
    private int _failures;
    private long _failedAt;

    /// <summary>Loads the voice, so that the first sentence does not wait for it.</summary>
    public Task WarmAsync(CancellationToken ct) => RunAsync(null, ct);

    /// <summary>Who stops waiting does not stop the sentence: the next one finds the worker free as soon as it is made.</summary>
    public async Task<SpokenAudio> SayAsync(Sentence sentence, CancellationToken ct) => (await RunAsync(sentence, ct))!;

    /// <summary>Ends the worker, also in the middle of a sentence.</summary>
    public void Stop()
    {
        Interlocked.Exchange(ref _child, null)?.Dispose();
        _failures = 0;
    }

    public void Dispose()
    {
        _bedtime?.Dispose();
        Stop();
    }

    private async Task<SpokenAudio?> RunAsync(Sentence? sentence, CancellationToken ct)
    {
        await _turn.WaitAsync(ct);
        return await Task.Run(() => TakeTurnAsync(sentence), CancellationToken.None).WaitAsync(ct);
    }

    private async Task<SpokenAudio?> TakeTurnAsync(Sentence? sentence)
    {
        try
        {
            if (_failures >= 2 && time.GetElapsedTime(_failedAt) < Rest) throw new VoiceException("the voice has just failed twice");
            using var limit = new CancellationTokenSource(Patience, time);
            try
            {
                var child = _child ?? await StartAsync(limit.Token);
                if (sentence is null) return null;
                await child.Input.WriteAsync(Encoding.UTF8.GetBytes(JsonSerializer.Serialize(sentence) + "\n"), limit.Token).AsTask().WaitAsync(limit.Token);
                await child.Input.FlushAsync(limit.Token).WaitAsync(limit.Token);
                var (rate, bytes) = await ReadAsync(child.Output, limit.Token);
                if (rate == VoiceWorker.Failed) throw new VoiceException(Encoding.UTF8.GetString(bytes));
                _failures = 0;
                return new(bytes, rate);
            }
            catch (Exception e)
            {
                _failures++;
                _failedAt = time.GetTimestamp();
                Interlocked.Exchange(ref _child, null)?.Dispose();
                if (e is VoiceException) throw;
                throw new VoiceException(limit.IsCancellationRequested ? "the voice is stuck" : "the voice has stopped", e);
            }
        }
        finally
        {
            _bedtime ??= time.CreateTimer(_ => Sleep(), null, Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
            _bedtime.Change(Quiet, Timeout.InfiniteTimeSpan);
            _turn.Release();
        }
    }

    private async Task<IVoiceChild> StartAsync(CancellationToken limit)
    {
        var from = time.GetTimestamp();
        var child = _child = start();
        var (rate, bytes) = await ReadAsync(child.Output, limit);
        if (rate == VoiceWorker.Failed) throw new VoiceException(Encoding.UTF8.GetString(bytes));
        log.LogInformation("Voice: ready in {Ms} ms", (int)time.GetElapsedTime(from).TotalMilliseconds);
        return child;
    }

    private void Sleep()
    {
        if (!_turn.Wait(0)) return; // it is speaking: the timer starts again after it
        try { Stop(); }
        finally { _turn.Release(); }
    }

    /// <summary>A read from a pipe cannot be cancelled: who waits goes away, and the end of the worker ends the read.</summary>
    private static async Task<(int Rate, byte[] Bytes)> ReadAsync(Stream stream, CancellationToken limit)
    {
        var head = new byte[8];
        await stream.ReadExactlyAsync(head, CancellationToken.None).AsTask().WaitAsync(limit);
        var length = BinaryPrimitives.ReadInt32LittleEndian(head.AsSpan(4));
        if (length is < 0 or > LongestSound) throw new InvalidDataException("not an answer of the voice");
        var bytes = new byte[length];
        await stream.ReadExactlyAsync(bytes, CancellationToken.None).AsTask().WaitAsync(limit);
        return (BinaryPrimitives.ReadInt32LittleEndian(head), bytes);
    }
}

/// <summary>This same program, started as a worker.</summary>
internal sealed class VoiceChild : IVoiceChild
{
    private readonly Process _process;

    public VoiceChild(string program, string folder)
    {
        var info = new ProcessStartInfo(program, [VoiceWorker.Argument, folder])
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
        };
        _process = Process.Start(info) ?? throw new IOException("the voice did not start");
    }

    public Stream Input => _process.StandardInput.BaseStream;
    public Stream Output => _process.StandardOutput.BaseStream;

    public void Dispose()
    {
        try
        {
            _process.Kill();
            _process.WaitForExit(3000); // its files can be deleted only when it is gone
        }
        catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { }
        _process.Dispose();
    }
}
