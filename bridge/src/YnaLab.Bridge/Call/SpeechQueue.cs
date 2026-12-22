using System.Threading.Channels;
using YnaLab.Bridge.Voice;

namespace YnaLab.Bridge.Call;

/// <summary>
/// Turns the sentences of a call into sound with a voice of the PC, one after the other and in order. It does not wait
/// for the phone: while a sound travels the next one is already being made.
/// </summary>
/// <param name="speaker">The voices.</param>
/// <param name="voice">The one chosen for the call.</param>
/// <param name="time">The clock.</param>
/// <param name="ready">Receives the id of each sentence with its sound, or null when there is none and the phone has to speak it.</param>
internal sealed class SpeechQueue(ISpeaker speaker, string voice, TimeProvider time, Action<string, SpokenAudio?> ready) : IDisposable
{
    /// <summary>After this the phone speaks the sentence with its own voice: a silence is worse than a different voice.</summary>
    public static readonly TimeSpan Limit = TimeSpan.FromSeconds(10);

    private readonly Lock _lock = new();
    private Round _round = null!;

    private sealed class Round
    {
        public readonly Channel<(string Id, string Text)> Sentences = Channel.CreateUnbounded<(string, string)>(new() { SingleReader = true });
        public readonly CancellationTokenSource Stop = new();
    }

    public void Start()
    {
        _ = Task.Run(() => speaker.WarmAsync(voice, CancellationToken.None)).ContinueWith(t => t.Exception, TaskContinuationOptions.OnlyOnFaulted);
        Clear();
    }

    public void Add(string id, string text)
    {
        lock (_lock) _round.Sentences.Writer.TryWrite((id, text));
    }

    /// <summary>Forgets what was not turned into sound yet.</summary>
    public void Clear()
    {
        lock (_lock)
        {
            Dispose();
            _round = new Round();
            _ = SpeakAsync(_round);
        }
    }

    public void Dispose()
    {
        lock (_lock) _round?.Stop.Cancel();
    }

    private async Task SpeakAsync(Round round)
    {
        try
        {
            await foreach (var (id, text) in round.Sentences.Reader.ReadAllAsync(round.Stop.Token))
            {
                var sound = await MakeAsync(text, round.Stop.Token);
                lock (_lock)
                {
                    if (round.Stop.IsCancellationRequested) return;
                    ready(id, sound);
                }
            }
        }
        catch (OperationCanceledException) { }
    }

    private async Task<SpokenAudio?> MakeAsync(string text, CancellationToken stop)
    {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(stop);
        using var timer = time.CreateTimer(_ => limit.Cancel(), null, Limit, Timeout.InfiniteTimeSpan);
        try
        {
            return await speaker.SpeakAsync(text, voice, limit.Token).WaitAsync(limit.Token);
        }
        catch (Exception) when (!stop.IsCancellationRequested)
        {
            return null; // the voice failed: the phone has its own
        }
    }
}
