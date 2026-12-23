using System.Security.Cryptography;
using System.Text.Json.Nodes;
using YnaLab.Bridge.Chat;
using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.Call;

/// <summary>
/// The Claude of one call: a single process from the first word to the last, started before it is needed and
/// restarted in the same conversation if it crashes or hangs. Every method returns at once.
/// </summary>
internal sealed class CallSession : IAsyncDisposable
{
    public static readonly TimeSpan WarmLimit = TimeSpan.FromSeconds(90);
    public static readonly TimeSpan StopLimit = TimeSpan.FromSeconds(3);
    public static readonly TimeSpan SilenceLimit = TimeSpan.FromSeconds(90);
    public static readonly TimeSpan CrashWindow = TimeSpan.FromSeconds(60);

    private const string NotHeard = "[Qui l'utente ti ha interrotto: a quello che ha detto fin qui non hai ancora risposto e non hai fatto niente. Poi ha detto:]";
    private const string HalfDone = "[Mentre lavoravi il programma si è chiuso ed è ripartito: controlla cosa è già stato fatto prima di rifarlo.]";
    private const string Forgotten = "[Il programma è ripartito da zero: non ricordi quello che vi siete detti prima in questa telefonata. Se serve, dillo.]";

    private enum State { Cold, Warming, Ready, Running, Stopping, Closed }

    private sealed class Turn(int number, string uuid, string prompt)
    {
        public int Number => number;
        public string Uuid => uuid;
        public string Prompt => prompt;
        public HashSet<string> OpenTools { get; } = [];
        public HashSet<string> Questions { get; } = [];
        public List<string?> Marks { get; } = [];
        public bool UsedTools, Spoke, ToldSlow;
        /// <summary>The text of the result was not written by Claude: it must not be spoken.</summary>
        public bool NotClaude;
        /// <summary>While stopping: the interrupt was received, and the turn is really over.</summary>
        public bool Received, Over;
    }

    private readonly IClaudeLauncher _launcher;
    private readonly IOwnSessions _own;
    private readonly TimeProvider _time;
    private readonly ILogger _log;
    private readonly ITimer _timer;
    private readonly Lock _lock = new();

    private State _state = State.Cold;
    private IClaudeProcess? _process;
    private int _starts;
    private string _sessionId = Guid.NewGuid().ToString();
    private bool _resume;
    private TaskCompletionSource _warmed = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private Turn? _turn;
    private int _turns;
    private string? _unheard;
    private int? _sendAs;
    private string? _note;
    private string _interruptId = "";
    private long _lastSign;
    private DateTimeOffset? _lastCrash;
    private DateTimeOffset? _limitEnds;

    public CallSession(IClaudeLauncher launcher, IOwnSessions own, TimeProvider time, string model, ILogger log)
    {
        (_launcher, _own, _time, Model, _log) = (launcher, own, time, model, log);
        _timer = time.CreateTimer(_ => OnTimer(), null, Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
    }

    public string Model { get; }

    /// <summary>Sent back by Claude's tools, so that the bridge knows whose they are.</summary>
    public string Key { get; } = Convert.ToHexString(RandomNumberGenerator.GetBytes(24));

    /// <summary>Receives the events, in order. Called with a lock held: it must only put them aside.</summary>
    public Action<CallEvent>? Sink { get; set; }

    /// <summary>Ends when the process now starting can answer.</summary>
    public Task Warmed
    {
        get { lock (_lock) return _warmed.Task; }
    }

    public void Warm()
    {
        lock (_lock)
        {
            if (_state == State.Cold) Start(null);
        }
    }

    /// <summary>Tells Claude something, interrupting what it is doing. Returns the number of the new turn.</summary>
    public int Say(string prompt)
    {
        lock (_lock)
        {
            ObjectDisposedException.ThrowIf(_state == State.Closed, this);
            StopTurn();
            _unheard = _unheard is null ? prompt : $"{_unheard}\n{NotHeard}\n{prompt}";
            _sendAs = ++_turns;
            if (_state == State.Cold) Start(null);
            else SendIfFree();
            return _turns;
        }
    }

    /// <summary>Stops the turn. Nothing more comes out of it.</summary>
    public void Interrupt()
    {
        lock (_lock)
        {
            StopTurn();
            _sendAs = null; // what was not sent yet goes with the next sentence
        }
    }

    public void Answer(string requestId, bool allow, JsonObject? input, string? message)
    {
        lock (_lock)
        {
            if (_state != State.Running || !_turn!.Questions.Remove(requestId)) return;
            _lastSign = _time.GetTimestamp();
            _process?.Write(allow ? ClaudeLine.Allow(requestId, input ?? []) : ClaudeLine.Deny(requestId, message ?? "No."));
        }
    }

    public async ValueTask DisposeAsync()
    {
        IClaudeProcess? process;
        lock (_lock)
        {
            if (_state == State.Closed) return;
            StopTurn();
            _state = State.Closed;
            (process, _process) = (_process, null);
            _warmed.TrySetCanceled();
        }
        await _timer.DisposeAsync();
        if (process is not null) await process.CloseAsync();
    }

    private void Emit(CallEvent e) => Sink?.Invoke(e);

    private void Arm(TimeSpan due) => _timer.Change(due, Timeout.InfiniteTimeSpan);

    // Starting

    private void Start(IClaudeProcess? dead)
    {
        _state = State.Warming;
        _lastSign = _time.GetTimestamp();
        if (_warmed.Task.IsCompleted) _warmed = new(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!_resume) _own.Add(_sessionId);
        var number = ++_starts;
        var start = new ClaudeStart(_sessionId, _resume, Model, Key);
        Arm(WarmLimit);
        _ = Task.Run(() => Launch(number, start, dead)); // starting a program takes tens of milliseconds
    }

    private void Launch(int number, ClaudeStart start, IClaudeProcess? dead)
    {
        dead?.Kill(); // two processes must not write the same conversation
        IClaudeProcess? process = null;
        ClaudeFailure? failure = null;
        try { process = _launcher.Start(start); }
        catch (ClaudeMissingException) { failure = new ClaudeFailure(ClaudeFailureKind.Missing); }
        catch (Exception ex)
        {
            _log.LogError(ex, "Claude did not start");
            failure = new ClaudeFailure(ClaudeFailureKind.Unknown, Words: "Sul PC Claude non riesce a partire. Riprova tra poco.");
        }
        lock (_lock)
        {
            if (_starts != number || _state != State.Warming)
            {
                process?.Kill();
                return;
            }
            if (process is null)
            {
                GiveUp(failure!);
                return;
            }
            _process = process;
            process.Write(ClaudeLine.Initialize());
        }
        _ = ReadAsync(process);
    }

    private async Task ReadAsync(IClaudeProcess process)
    {
        await foreach (var line in process.Lines.ReadAllAsync())
        {
            var read = ClaudeLine.Parse(line);
            lock (_lock)
            {
                if (process != _process) return;
                _lastSign = _time.GetTimestamp();
                if (read is not null) On(read);
            }
        }
        lock (_lock)
        {
            if (process == _process) Crashed("it exited");
        }
    }

    // Turns

    private void SendIfFree()
    {
        if (_state != State.Ready || _sendAs is not { } number || _unheard is null) return;
        _turn = new Turn(number, Guid.NewGuid().ToString(), _unheard);
        (_unheard, _sendAs) = (null, null);
        _state = State.Running;
        _lastSign = _time.GetTimestamp();
        Arm(SilenceLimit);
        _process!.Write(ClaudeLine.User(_turn.Uuid, _note is null ? _turn.Prompt : $"{_note}\n{_turn.Prompt}"));
        _note = null;
    }

    private void StopTurn()
    {
        if (_state != State.Running) return;
        _state = State.Stopping;
        _interruptId = $"stop-{_turn!.Number}";
        Arm(StopLimit);
        _process!.Write(ClaudeLine.Interrupt(_interruptId));
    }

    private void Free()
    {
        _turn = null;
        _state = State.Ready;
        _timer.Change(Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
        SendIfFree();
    }

    private void On(ClaudeLine line)
    {
        switch (line)
        {
            case Initialized when _state == State.Warming:
                _warmed.TrySetResult();
                Free();
                break;
            case TurnBegins begins:
                if (!_resume) _log.LogInformation("Call session {Session}, Claude Code {Version}", begins.SessionId, begins.Version);
                _resume = true;
                if (begins.SessionId is { } id && id != _sessionId) _own.Add(_sessionId = id);
                break;
            case LimitReached limit:
                _limitEnds = limit.ResetsAt;
                break;
            case ToolWanted wanted when _state != State.Running:
                _process!.Write(ClaudeLine.Deny(wanted.RequestId, "Interrotto."));
                break;
            default:
                if (_turn is not { } turn) break;
                if (_state == State.Stopping) OnWhileStopping(turn, line);
                else OnWhileRunning(turn, line);
                break;
        }
    }

    private void OnWhileStopping(Turn turn, ClaudeLine line)
    {
        switch (line)
        {
            case Interrupted answer when answer.RequestId == _interruptId:
                turn.Received = true;
                if (!answer.Cancelled.Contains(turn.Uuid)) break;
                // Claude never read it, and no result will come.
                turn.Over = true;
                _unheard = _unheard is null ? turn.Prompt : $"{turn.Prompt}\n{NotHeard}\n{_unheard}";
                break;
            case TurnResult:
                turn.Over = true;
                break;
        }
        if (turn is { Received: true, Over: true }) Free();
    }

    private void OnWhileRunning(Turn turn, ClaudeLine line)
    {
        switch (line)
        {
            case TextDelta { Text.Length: > 0 } text:
                turn.Spoke = true;
                Emit(new TextPiece(turn.Number, text.Text));
                break;
            case BlockEnds:
                Emit(new TextEnded(turn.Number));
                break;
            case ToolBegins tool:
                Emit(new ToolStarted(turn.Number, tool.Tool));
                break;
            case ClaudeBlock block:
                turn.UsedTools |= block.Tools.Count > 0;
                turn.OpenTools.UnionWith(block.Tools);
                turn.Marks.Add(block.Error);
                turn.Marks.Add(block.ApiError);
                turn.NotClaude |= block.Synthetic || block.Error is not null;
                break;
            case ToolsDone done:
                turn.OpenTools.ExceptWith(done.Tools);
                break;
            case ToolWanted wanted:
                turn.Questions.Add(wanted.RequestId);
                Emit(new ApprovalWanted(turn.Number, wanted.RequestId, wanted.Tool, wanted.Input));
                break;
            case ToolWithdrawn gone when turn.Questions.Remove(gone.RequestId):
                Emit(new ApprovalGone(turn.Number, gone.RequestId));
                break;
            case Retrying { Attempt: > 1 } when !turn.ToldSlow:
                turn.ToldSlow = true;
                Emit(new Slow(turn.Number));
                break;
            case TurnResult result:
                Finish(turn, result);
                break;
        }
    }

    private void Finish(Turn turn, TurnResult result)
    {
        ClaudeFailure? failure = null;
        if (result.IsError || turn is { NotClaude: true, Spoke: false })
        {
            failure = ClaudeFailure.From(turn.Marks.Append(result.ApiError), result.Status, _limitEnds);
            _log.LogWarning("Claude's turn failed ({Kind}): {Text}", failure.Code, result.Text);
        }
        else if (!turn.Spoke && !string.IsNullOrWhiteSpace(result.Text))
        {
            Emit(new TextPiece(turn.Number, result.Text));
            Emit(new TextEnded(turn.Number));
        }
        Emit(new TurnEnded(turn.Number, failure));
        Free();
        if (failure?.Kind == ClaudeFailureKind.Login) Cool(); // a new process reads the new login
    }

    // Trouble

    private void OnTimer()
    {
        lock (_lock)
        {
            switch (_state)
            {
                case State.Warming:
                    Crashed("it was not ready in time");
                    break;
                case State.Stopping:
                    Crashed("it did not stop");
                    break;
                case State.Running when _turn!.OpenTools.Count > 0 || _turn.Questions.Count > 0:
                    Arm(SilenceLimit); // it is waiting for a command or for the user
                    break;
                case State.Running:
                    var left = SilenceLimit - _time.GetElapsedTime(_lastSign);
                    if (left > TimeSpan.Zero) Arm(left);
                    else Crashed("it said nothing for too long");
                    break;
            }
        }
    }

    private void Crashed(string why)
    {
        var dead = _process;
        _process = null;
        _log.LogWarning("Claude is started again: {Why}. {Errors}", why, string.Join(" | ", dead?.LastErrors ?? []));
        if (_state == State.Warming && _resume)
        {
            // The conversation cannot be continued: better a Claude that forgot than none.
            (_resume, _sessionId, _note) = (false, Guid.NewGuid().ToString(), Forgotten);
            Emit(new Forgot(_turns));
            Start(dead);
            return;
        }

        var now = _time.GetUtcNow();
        var again = now - _lastCrash < CrashWindow;
        _lastCrash = again ? null : now;
        if (_state == State.Running)
        {
            var turn = _turn!;
            if (turn.UsedTools)
            {
                _note = HalfDone;
                Emit(new TurnEnded(turn.Number, new ClaudeFailure(ClaudeFailureKind.Unknown, Words: "Claude si è chiuso mentre lavorava. Vuoi che continui?")));
            }
            else
            {
                (_unheard, _sendAs) = (turn.Prompt, turn.Number);
                if (!again) Emit(new Restarted(turn.Number));
            }
        }
        _turn = null;
        if (!again)
        {
            Start(dead);
            return;
        }
        if (dead is not null) _ = Task.Run(dead.Kill);
        GiveUp(new ClaudeFailure(ClaudeFailureKind.Unknown, Words: "Claude sul PC si è chiuso due volte di seguito. Riprova tra poco."));
    }

    /// <summary>No process until the next sentence.</summary>
    private void GiveUp(ClaudeFailure failure)
    {
        if (_sendAs is { } number) Emit(new TurnEnded(number, failure));
        (_unheard, _sendAs, _turn) = (null, null, null);
        _warmed.TrySetCanceled();
        Cool();
    }

    private void Cool()
    {
        _state = State.Cold;
        _timer.Change(Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
        if (_process is { } process) _ = process.CloseAsync();
        _process = null;
    }
}
