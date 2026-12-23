using System.IO.Pipelines;
using System.Text;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using YnaLab.Bridge.Voice;

namespace YnaLab.Bridge.Tests.Voice;

/// <summary>Its sound is the text itself. "crash" ends the worker, "error" is refused, "hang" never comes back.</summary>
internal sealed class PretendEngine : IVoiceEngine
{
    public readonly SemaphoreSlim Go = new(0);
    public volatile bool Waits;
    public List<Sentence> Said { get; } = [];

    public SpokenAudio Speak(Sentence sentence)
    {
        lock (Said) Said.Add(sentence);
        if (Waits || sentence.Text == "hang") Go.Wait();
        if (sentence.Text == "crash") throw new IOException("the library fell");
        if (sentence.Text == "error") throw new InvalidOperationException("no sound");
        return new(Encoding.UTF8.GetBytes(sentence.Text), 44_100);
    }

    public void Dispose() { }
}

/// <summary>The real worker loop, on a thread instead of in a process.</summary>
internal sealed class PretendChild : IVoiceChild
{
    private readonly Pipe _in = new(), _out = new();

    public PretendChild(IVoiceEngine engine)
    {
        Input = _in.Writer.AsStream();
        Output = _out.Reader.AsStream();
        Loop = Task.Factory.StartNew(() =>
        {
            VoiceWorker.Serve(_in.Reader.AsStream(), _out.Writer.AsStream(), () => engine);
            _out.Writer.Complete();
        }, TaskCreationOptions.LongRunning);
    }

    public Task Loop { get; }
    public Stream Input { get; }
    public Stream Output { get; }
    public bool IsGone { get; private set; }

    public void Dispose()
    {
        IsGone = true;
        _in.Writer.Complete();
        _out.Writer.CancelPendingFlush();
        _out.Reader.CancelPendingRead();
    }
}

public sealed class VoiceProcessTests : IDisposable
{
    private readonly FakeTimeProvider _time = new();
    private readonly PretendEngine _engine = new();
    private readonly List<PretendChild> _children = [];
    private readonly VoiceProcess _voice;

    public VoiceProcessTests() => _voice = new(() =>
    {
        var child = new PretendChild(_engine);
        lock (_children) _children.Add(child);
        return child;
    }, _time, NullLogger<VoiceProcess>.Instance);

    public void Dispose()
    {
        _engine.Go.Release(100);
        _voice.Dispose();
    }

    private async Task<string> SayAsync(string text, CancellationToken ct = default) => Encoding.UTF8.GetString((await _voice.SayAsync(new(text, 0, 5), ct)).Pcm);

    [Fact]
    public async Task One_worker_says_every_sentence_in_order()
    {
        await _voice.WarmAsync(default);
        var said = await Task.WhenAll(Enumerable.Range(0, 20).Select(i => SayAsync($"città numero {i}\ncon a capo")));
        Assert.Equal(Enumerable.Range(0, 20).Select(i => $"città numero {i}\ncon a capo"), said);
        Assert.Single(_children);
    }

    [Fact]
    public async Task A_refused_sentence_and_a_crash_do_not_stop_the_next_one()
    {
        await Assert.ThrowsAsync<VoiceException>(() => SayAsync("error"));
        Assert.Equal("dopo", await SayAsync("dopo"));
        await Assert.ThrowsAsync<VoiceException>(() => SayAsync("crash"));
        Assert.Equal("ancora", await SayAsync("ancora"));
    }

    [Fact]
    public async Task Who_is_interrupted_leaves_at_once_and_the_next_sentence_is_the_right_one()
    {
        await SayAsync("prima");
        _engine.Waits = true;
        using var stop = new CancellationTokenSource();
        var interrupted = SayAsync("interrotta", stop.Token);
        await Eventually.TrueAsync(() => { lock (_engine.Said) return _engine.Said.Count == 2; });
        stop.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => interrupted);
        _engine.Waits = false;
        var next = SayAsync("nuova");
        _engine.Go.Release();
        Assert.Equal("nuova", await next);
        Assert.Single(_children);
    }

    [Fact]
    public async Task A_stuck_worker_is_replaced()
    {
        await _voice.WarmAsync(default);
        var stuck = SayAsync("hang");
        await Eventually.TrueAsync(() => { lock (_engine.Said) return _engine.Said.Count == 1; });
        _time.Advance(VoiceProcess.Patience);
        await Assert.ThrowsAsync<VoiceException>(() => stuck);
        Assert.True(_children[0].IsGone);
        Assert.Equal("dopo", await SayAsync("dopo"));
        Assert.Equal(2, _children.Count);
    }

    [Fact]
    public async Task After_two_failures_it_rests_for_a_minute()
    {
        await Assert.ThrowsAsync<VoiceException>(() => SayAsync("crash"));
        await Assert.ThrowsAsync<VoiceException>(() => SayAsync("crash"));
        var started = _children.Count;
        await Assert.ThrowsAsync<VoiceException>(() => SayAsync("ciao"));
        Assert.Equal(started, _children.Count);
        _time.Advance(VoiceProcess.Rest);
        Assert.Equal("ciao", await SayAsync("ciao"));
    }

    [Fact]
    public async Task It_goes_away_after_some_quiet_minutes_and_comes_back()
    {
        await SayAsync("ciao");
        _time.Advance(VoiceProcess.Quiet - TimeSpan.FromSeconds(1));
        await SayAsync("ancora");
        _time.Advance(VoiceProcess.Quiet - TimeSpan.FromSeconds(1));
        Assert.False(_children[0].IsGone);
        _time.Advance(TimeSpan.FromSeconds(1));
        Assert.True(_children[0].IsGone);
        Assert.Equal("eccomi", await SayAsync("eccomi"));
    }

    [Fact]
    public async Task A_voice_that_cannot_be_loaded_says_why()
    {
        using var voice = new VoiceProcess(() => new PretendChild(null!), _time, NullLogger<VoiceProcess>.Instance);
        await Assert.ThrowsAsync<VoiceException>(() => voice.SayAsync(new("ciao", 0, 5), default));
    }

    [Fact]
    public void The_silence_at_both_ends_is_cut_and_a_breath_stays()
    {
        var samples = new float[3000];
        for (var i = 1000; i < 2000; i++) samples[i] = i % 2 == 0 ? 0.5f : -0.5f;
        samples[10] = 0.001f; // the breath of the model
        var pcm = Sound.ToPcm(samples, 1000);
        Assert.Equal(60 + 1000 + 180, pcm.Length);
        Assert.Equal(0, pcm[59]);
        Assert.Equal(16_384, pcm[60]);
        Assert.All(Sound.ToPcm(new float[500], 1000), s => Assert.Equal(0, s));
    }
}
