namespace YnaLab.Bridge.Chats;

/// <summary>
/// Sends what the user writes on the phone to a chat (docs/api.md, "Ways to reply"). Two rules above all: the same
/// message never goes twice, and the file of a chat never has two Claudes writing in it.
/// </summary>
internal sealed class ChatReplies(
    ChatCatalog catalog,
    ChatIndex index,
    LiveSessions live,
    ChatRuns runs,
    ReplyLog replies,
    Deliveries deliveries,
    ChatMonitor monitor,
    IClaudeStarter claude,
    NoteHelper helper,
    TimeProvider time,
    ILogger<ChatReplies> log) : IChatReplies
{
    private static readonly TimeSpan ClosingPatience = TimeSpan.FromSeconds(15);
    private static readonly string[] Conversation = ["--input-format", "stream-json", "--output-format", "stream-json", "--verbose"];

    /// <summary>One reply at a time, so that two together cannot both find the chat closed.</summary>
    private readonly SemaphoreSlim _sending = new(1, 1);

    public async Task<ReplyTicket> SendAsync(string chatId, string text, string via, string clientId, CancellationToken ct)
    {
        await _sending.WaitAsync(ct);
        try
        {
            if (replies.Find(clientId) is { } sent) return Repeat(sent, text);

            live.Refresh();
            await index.RefreshAsync(ct: ct);
            if (catalog.FindMine(chatId) is not { } chat || catalog.Find(chatId) is not { } info) throw new ChatNotFoundException();
            via = Choose(via, info);
            // From here on the phone may go away: what was begun is brought to its end.
            return via switch
            {
                ReplyWays.Resume => await ResumeAsync(chat, text, clientId),
                ReplyWays.Copy => await CopyAsync(chat, text, clientId),
                _ => SendNote(chat, text, clientId),
            };
        }
        finally
        {
            _sending.Release();
        }
    }

    private static string Choose(string via, ChatInfo info)
    {
        var way = via == ReplyWays.Auto ? info.Reply[0] : via;
        if (way == ReplyWays.Screen)
            throw new ReplyRefusedException(info.State is ChatState.Asks or ChatState.NeedsApproval
                ? "Questa chat aspetta una tua scelta sul PC: aprila sullo schermo."
                : "Apri la chat sullo schermo del PC e scrivi lì.");
        if (info.Reply.Contains(way)) return way;
        throw new ReplyRefusedException(way switch
        {
            ReplyWays.Resume => "Questa chat è aperta sul PC: puoi mandarle un messaggio, oppure continuare in una copia.",
            ReplyWays.Note when info.State == ChatState.Closed => "Questa chat è chiusa: puoi riprenderla da qui.",
            ReplyWays.Note => "A questa chat non posso mandare messaggi: continua in una copia.",
            _ => "Questa chat sta già rispondendo a te: scrivile direttamente.",
        });
    }

    /// <summary>The phone did not hear the answer, or the bridge was restarted: it is told again where the reply got to.</summary>
    private ReplyTicket Repeat(SentReply sent, string text)
    {
        if (!deliveries.Repeat(sent.ClientId))
            deliveries.Add(new Delivery(sent.DeliveryId, sent.ClientId, sent.ChatId, sent.Via, sent.Via == ReplyWays.Note ? OwnNote.Sign(text) : text, sent.From, sent.At));
        monitor.LookNow();
        return new ReplyTicket(sent.DeliveryId, sent.Via);
    }

    private async Task<ReplyTicket> ResumeAsync(Transcript chat, string text, string clientId)
    {
        var sent = Log(clientId, ReplyWays.Resume, chat.Id, chat.Offset);
        if (runs.Find(chat.Id) is { } running)
        {
            if (await running.TrySendAsync(sent.DeliveryId, text, CancellationToken.None)) return Follow(sent, text, running);
            try { await running.Ended.WaitAsync(ClosingPatience, time); }
            catch (TimeoutException) { throw Refuse(sent, "Claude sta ancora chiudendo questa chat. Riprova tra poco."); }
        }
        var run = Start(chat, sent, chat.Id, ["-p", "--resume", chat.Id, .. Conversation, .. PermissionsOf(chat)]);
        return await BeginAsync(run, sent, text);
    }

    private Task<ReplyTicket> CopyAsync(Transcript chat, string text, string clientId)
    {
        var copyId = Guid.NewGuid().ToString();
        var sent = Log(clientId, ReplyWays.Copy, copyId, from: long.MaxValue);
        var run = Start(chat, sent, copyId, ["-p", "--resume", chat.Id, "--fork-session", "--session-id", copyId, .. Conversation, .. PermissionsOf(chat)]);
        return BeginAsync(run, sent, text);
    }

    private ReplyTicket SendNote(Transcript chat, string text, string clientId)
    {
        if (text.Length > NoteHelper.LongestText)
            throw new ReplyRefusedException("Il messaggio è troppo lungo per una chat aperta sul PC: accorcialo, oppure continua in una copia.");
        if (live.Find(chat.Id)?.InboxPath is not { } inbox) throw new ReplyRefusedException("Questa chat si è appena chiusa. Riprova.");
        var sent = Log(clientId, ReplyWays.Note, chat.Id, chat.Offset);
        var signed = OwnNote.Sign(text);
        var delivery = new Delivery(sent.DeliveryId, clientId, chat.Id, sent.Via, signed, sent.From, sent.At);
        deliveries.Add(delivery);
        _ = Task.Run(async () =>
        {
            var outcome = await helper.SendAsync(inbox, signed);
            delivery.NoteId = outcome.NoteId;
            if (outcome.IsSent == false) deliveries.Fail(delivery, "Il messaggio non è arrivato alla chat. Riprova, oppure aprila sullo schermo del PC.");
            monitor.LookNow();
        });
        return new ReplyTicket(sent.DeliveryId, sent.Via);
    }

    /// <summary>Written down before sending: if everything stops in the middle, the reply is in doubt but never sent twice.</summary>
    private SentReply Log(string clientId, string via, string chatId, long from)
    {
        var sent = new SentReply(clientId, Guid.NewGuid().ToString(), via, chatId, from, time.GetUtcNow());
        replies.Add(sent);
        return sent;
    }

    private ReplyRefusedException Refuse(SentReply sent, string reason)
    {
        replies.Remove(sent);
        return new ReplyRefusedException(reason);
    }

    private ChatRun Start(Transcript chat, SentReply sent, string runningId, string[] args)
    {
        if (chat.Folder is not { } folder || !Directory.Exists(folder)) throw Refuse(sent, "La cartella di questa chat non c'è più sul PC.");
        live.Refresh();
        if (sent.Via == ReplyWays.Resume && live.Find(chat.Id) is not null)
            throw Refuse(sent, "Questa chat è appena stata aperta sul PC. Riprova: le arriverà come messaggio.");
        try
        {
            var run = new ChatRun(runningId, claude.Start(args, folder), id => HasArrivedAsync(runningId, id), time, log);
            runs.Add(run);
            return run;
        }
        catch (InvalidOperationException e)
        {
            log.LogWarning("Claude could not be started for a reply: {Reason}", e.Message);
            throw Refuse(sent, "Non riesco ad avviare Claude sul PC.");
        }
    }

    private async Task<ReplyTicket> BeginAsync(ChatRun run, SentReply sent, string text)
    {
        var isWritten = await run.TrySendAsync(sent.DeliveryId, text, CancellationToken.None);
        run.Begin();
        _ = run.Ended.ContinueWith(_ =>
        {
            runs.Remove(run);
            monitor.LookNow();
        }, TaskScheduler.Default);
        return isWritten ? Follow(sent, text, run) : throw Refuse(sent, "Claude si è chiuso appena avviato. Riprova.");
    }

    private ReplyTicket Follow(SentReply sent, string text, ChatRun run)
    {
        deliveries.Add(new Delivery(sent.DeliveryId, sent.ClientId, sent.ChatId, sent.Via, text, sent.From, sent.At) { Run = run });
        return new ReplyTicket(sent.DeliveryId, sent.Via);
    }

    private async Task<bool> HasArrivedAsync(string chatId, string messageId)
    {
        await index.RefreshAsync();
        if (index.Find(chatId) is not { } chat) return false;
        lock (chat.Gate) return chat.Entries.Exists(e => string.Equals(e.Id, messageId, StringComparison.OrdinalIgnoreCase));
    }

    /// <summary>
    /// The chat keeps its own way of asking permission, except "never ask": nobody is in front of the PC to stop Claude,
    /// so it becomes "auto", where Claude Code itself judges every action. The mode is always said, because without it
    /// the settings of the PC decide, and they could allow more than the chat did.
    /// </summary>
    private static string[] PermissionsOf(Transcript chat) => ["--permission-mode", chat.PermissionMode switch
    {
        "acceptEdits" or "auto" or "plan" => chat.PermissionMode,
        "bypassPermissions" => "auto",
        _ => "default",
    }];
}
