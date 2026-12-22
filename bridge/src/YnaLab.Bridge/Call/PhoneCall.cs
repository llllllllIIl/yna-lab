using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading.Channels;
using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Voice;

namespace YnaLab.Bridge.Call;

/// <summary>What every call uses.</summary>
internal sealed record CallServices(IChatCatalog Chats, ISpeaker Speaker, ApprovalWriter Writer, TimeProvider Time);

/// <summary>
/// One call, from "hello" to "bye": joins the phone and Claude and survives the drops of the connection.
/// Whatever happens (words of the phone, events of Claude, timers, sounds) is handled one thing at a time, in order.
/// </summary>
internal sealed class PhoneCall
{
    /// <summary>How long a call waits for a phone that disappeared.</summary>
    public static readonly TimeSpan Grace = TimeSpan.FromSeconds(60);

    private readonly CallSession _session;
    private readonly CallServices _services;
    private readonly ContextBlock _context;
    private readonly SentenceCutter _cutter = new();
    private readonly Approvals _approvals;
    private readonly PhoneRequests _requests;
    private readonly Channel<Action> _todo = Channel.CreateUnbounded<Action>(new() { SingleReader = true });
    private readonly TaskCompletionSource _ended = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly ILogger _log;

    private readonly HashSet<string> _heard = [];
    private readonly HashSet<string> _toBeSpoken = [];
    private SpeechQueue? _speech;
    private string? _voice;
    private (object Connection, Action Replaced)? _phone;
    private ITimer? _grace;
    private int? _turn;
    private int _sentences;
    private (string Kind, string Text)? _activity;
    private bool _over;

    public PhoneCall(CallHello hello, CallSession session, CallServices services, ILogger log)
    {
        (_session, _services, _log) = (session, services, log);
        Id = hello.CallId;
        Messages = new MessageLog(hello.LastSeq);
        Memory = new CallMemory(services.Chats, services.Time);
        _context = new ContextBlock(Memory, services.Chats);
        _approvals = new Approvals(Messages, services.Time, a => Later(a));
        _requests = new PhoneRequests(Messages, services.Time, a => Later(a));
        session.Sink = e => Later(() => On(e));
        _ = WorkAsync();
    }

    public string Id { get; }
    public string Key => _session.Key;
    public MessageLog Messages { get; }
    public CallMemory Memory { get; }

    /// <summary>Ends when the call is over and its Claude is closed.</summary>
    public Task Ended => _ended.Task;

    /// <summary>A phone says hello: the first time, or again after a drop. The one that was there before is replaced.</summary>
    /// <param name="phone">The connection.</param>
    /// <param name="hello">Its first message.</param>
    /// <param name="replaced">Called if another connection takes its place.</param>
    /// <returns>True when <see cref="Messages"/> can be read; false if the call is over.</returns>
    public async Task<bool> ConnectAsync(object phone, CallHello hello, Action replaced)
    {
        var connected = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        Later(() =>
        {
            Connect(phone, hello, replaced);
            connected.SetResult();
        });
        await Task.WhenAny(connected.Task, Ended);
        return connected.Task.IsCompleted;
    }

    public void Disconnect(object phone) => Later(() =>
    {
        if (_phone?.Connection != phone) return;
        _phone = null;
        _grace = _services.Time.CreateTimer(_ => Later(() =>
        {
            if (_phone is null) End(null);
        }), null, Grace, Timeout.InfiniteTimeSpan);
    });

    /// <summary>A message of the phone, after its hello.</summary>
    public void Receive(JsonElement message) => Later(() =>
    {
        switch (Json.Text(message, "type"))
        {
            case "say" when Json.Text(message, "id") is { Length: > 0 } id:
                Say(id, Json.Text(message, "text")?.Trim() ?? "", Json.Get(message, "context") ?? default);
                break;
            case "interrupt":
                Stop();
                break;
            case "permission_response" when Json.Text(message, "id") is { } id:
                _approvals.Resolve(id, Json.IsTrue(message, "allow") ? "allowed" : "denied");
                break;
            case "phone_result" when Json.Text(message, "id") is { } id:
                _requests.Settle(id, new PhoneAnswer(Json.IsTrue(message, "ok"), Json.Get(message, "result") ?? default, Json.Text(message, "error") ?? "failed"));
                break;
            case "bye":
                End(null);
                break;
        }
    });

    /// <summary>Ends the call. Text: why, for the user; null when the phone wanted it.</summary>
    public void Close(string? text) => Later(() => End(text));

    /// <summary>For the tools: something that only the phone can do.</summary>
    public async Task<PhoneAnswer> AskPhoneAsync(string op, JsonObject args, CancellationToken ct)
    {
        var answer = new TaskCompletionSource<PhoneAnswer>(TaskCreationOptions.RunContinuationsAsynchronously);
        string? id = null;
        Later(() => id = _requests.Send(op, args, answer));
        await using var stop = ct.Register(() => Later(() => _requests.Settle(id!, PhoneAnswer.None)));
        await Task.WhenAny(answer.Task, Ended); // a call that ends may not have looked at the request
        return answer.Task.IsCompleted ? answer.Task.Result : PhoneAnswer.None;
    }

    /// <summary>For a Claude that asks with a tool: the user's yes or no to something that it wants to do.</summary>
    public async Task<UserAnswer> AskUserAsync(string tool, JsonElement input, CancellationToken ct)
    {
        var answer = new TaskCompletionSource<UserAnswer>(TaskCreationOptions.RunContinuationsAsynchronously);
        var id = Guid.NewGuid().ToString();
        Later(() =>
        {
            if (_turn is null) answer.TrySetResult(UserAnswer.None);
            else Ask(id, tool, input, a => answer.TrySetResult(a));
        });
        await using var stop = ct.Register(() => Later(() => _approvals.Withdraw(id)));
        await Task.WhenAny(answer.Task, Ended);
        return answer.Task.IsCompleted ? answer.Task.Result : UserAnswer.None;
    }

    public void ShowChat(string chatId, string? image) => Later(() => Messages.Add(new { type = "show_chat", chatId, image }));

    private bool Later(Action action) => _todo.Writer.TryWrite(action);

    private async Task WorkAsync()
    {
        await foreach (var action in _todo.Reader.ReadAllAsync())
        {
            try
            {
                if (!_over) action();
            }
            catch (Exception ex)
            {
                _log.LogError(ex, "Call {Call}: a step failed", Id);
            }
        }
        await _session.DisposeAsync();
        _ended.TrySetResult();
    }

    // The phone

    private void Connect(object phone, CallHello hello, Action replaced)
    {
        var resumed = _phone is not null || _grace is not null;
        _phone?.Replaced();
        _phone = (phone, replaced);
        _grace?.Dispose();
        _grace = null;
        ChangeVoice(hello.Voice);
        _context.Mode = hello.Mode;
        _context.Update(hello.Context);
        Messages.Remove("ready");
        if (!resumed && hello.Mode == "briefing") StartTurn(Try(() => BriefingOpening.Write(_services.Chats, Memory.Now)) ?? BriefingOpening.WithoutChats);
        var warmed = _session.Warmed;
        Messages.Add(new { type = "ready", resumed, running = _turn is not null, starting = !warmed.IsCompleted, approvals = _approvals.Pending }, key: "ready");
        if (!warmed.IsCompleted) _ = TellWhenStartedAsync(warmed);
    }

    private async Task TellWhenStartedAsync(Task warmed)
    {
        await warmed.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
        if (!warmed.IsCompletedSuccessfully) return; // the next sentence of the user tries again and says why
        Later(() =>
        {
            Messages.Remove("started");
            Messages.Add(new { type = "started" }, key: "started");
        });
    }

    private void Say(string id, string text, JsonElement context)
    {
        var isNew = _heard.Add(id) && text.Length > 0;
        if (isNew) Stop();
        Messages.Add(new { type = "heard", id });
        if (!isNew) return;
        _context.Update(context);
        StartTurn(text);
    }

    /// <summary>Silence at once: nothing more of this turn, not even the sounds still to be sent.</summary>
    private void Stop()
    {
        _toBeSpoken.Clear();
        _speech?.Clear();
        Messages.RemoveSounds();
        if (_turn is null) return;
        _session.Interrupt();
        EndTurn("interrupted", null, null);
    }

    private void StartTurn(string words)
    {
        _cutter.Reset();
        _activity = null;
        _turn = _session.Say($"{Try(_context.Next)}\n{words}");
    }

    /// <summary>What Claude should know besides the user's words. If it fails the call goes on: silence would be worse.</summary>
    private string? Try(Func<string> write)
    {
        try { return write(); }
        catch (Exception ex)
        {
            _log.LogError(ex, "Call {Call}: Claude is told less than usual", Id);
            return null;
        }
    }

    private void EndTurn(string outcome, string? error, string? text)
    {
        _turn = null;
        _approvals.CancelAll();
        Messages.Add(new { type = "turn_end", outcome, error, text });
    }

    private void ChangeVoice(string? voice)
    {
        if (voice == _voice) return;
        _voice = voice;
        _speech?.Dispose();
        _speech = voice is null ? null : new SpeechQueue(_services.Speaker, voice, _services.Time, (id, sound) => Later(() => Spoken(id, sound)));
        _speech?.Start();
        foreach (var id in _toBeSpoken) Messages.Add(new { type = "no_audio", id });
        _toBeSpoken.Clear();
    }

    private void End(string? text)
    {
        _over = true;
        _grace?.Dispose();
        _speech?.Dispose();
        _approvals.CancelAll();
        _requests.GiveUp();
        if (text is not null) Messages.Add(new { type = "ended", text });
        _todo.Writer.TryComplete();
    }

    // Claude

    private void On(CallEvent e)
    {
        if (e is Forgot) _context.Restart();
        if (e.Turn != _turn) return;
        switch (e)
        {
            case TextPiece piece:
                foreach (var sentence in _cutter.Add(piece.Text)) Speak(sentence);
                break;
            case TextEnded:
                SpeakTheRest();
                break;
            case ToolStarted tool:
                SpeakTheRest();
                Show(Activities.Of(tool.Tool));
                break;
            case ApprovalWanted wanted:
                SpeakTheRest();
                Ask(wanted.RequestId, wanted.Tool, wanted.Input, a => _session.Answer(wanted.RequestId, a.Allow, a.Input, a.Message));
                break;
            case ApprovalGone gone:
                _approvals.Withdraw(gone.RequestId);
                break;
            case Slow:
                Show(Activities.SlowLink);
                break;
            case Restarted:
                _cutter.Reset();
                Speak("Un attimo, riparto.");
                break;
            case TurnEnded { Failure: null }:
                SpeakTheRest();
                EndTurn("done", null, null);
                break;
            case TurnEnded { Failure: { } failure }:
                SpeakTheRest();
                EndTurn("error", failure.Code, failure.Sentence(Memory.Now));
                break;
        }
    }

    private void Ask(string requestId, string tool, JsonElement input, Action<UserAnswer> answer)
    {
        ApprovalPlan plan;
        try { plan = _services.Writer.Write(tool, input, Memory); }
        catch (Exception ex)
        {
            _log.LogError(ex, "Call {Call}: no question for {Tool}", Id, tool);
            plan = new Refuse("Il programma sul PC non riesce a chiederlo all'utente. Non è stato fatto niente.");
        }
        switch (plan)
        {
            case Refuse refuse:
                answer(new UserAnswer(false, null, refuse.Message));
                break;
            case Ask ask:
                var sentence = NextSentence();
                _approvals.Add(requestId, sentence, ask, answer);
                MakeSound(sentence, ask.Question);
                break;
        }
    }

    private void Show((string Kind, string Text) activity)
    {
        if (_activity == activity) return;
        _activity = activity;
        Messages.Add(new { type = "activity", kind = activity.Kind, text = activity.Text });
    }

    private void SpeakTheRest()
    {
        foreach (var sentence in _cutter.Flush()) Speak(sentence);
    }

    private void Speak(string text)
    {
        var id = NextSentence();
        Messages.Add(new { type = "sentence", id, text });
        MakeSound(id, text);
    }

    private string NextSentence() => $"s{++_sentences}";

    private void MakeSound(string id, string text)
    {
        if (_speech is null) return;
        _toBeSpoken.Add(id);
        _speech.Add(id, text);
    }

    private void Spoken(string id, SpokenAudio? sound)
    {
        if (!_toBeSpoken.Remove(id)) return; // interrupted in the meantime
        if (sound is null) Messages.Add(new { type = "no_audio", id });
        else Messages.Add(new { type = "audio", id, rate = sound.SampleRate }, sound.Pcm);
    }
}
