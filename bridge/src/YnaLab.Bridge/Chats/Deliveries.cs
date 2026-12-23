using System.Net;
using YnaLab.Bridge.Events;

namespace YnaLab.Bridge.Chats;

/// <summary>One reply of the user on its way to a chat.</summary>
/// <param name="From">How much of the chat's file existed before sending: the reply can only be after it.</param>
internal sealed record Delivery(string Id, string ClientId, string ChatId, string Via, string Text, long From, DateTimeOffset At)
{
    public string State { get; set; } = Deliveries.Sent;
    public string? Words { get; set; }

    /// <summary>The number that SendMessage gave to a note.</summary>
    public string? NoteId { get; set; }

    /// <summary>The Claude that the bridge started for it.</summary>
    public ChatRun? Run { get; init; }
}

/// <summary>
/// Follows the replies in the files of the chats, the only proof that they arrived, and tells the phones
/// (docs/api.md, "delivery"). A reply is never sent again by itself.
/// </summary>
internal sealed class Deliveries(ChatIndex index, LiveSessions live, ChatRuns runs, IEventBus bus, TimeProvider time)
{
    public const string Sent = "sent", Delivered = "delivered", Working = "working", Answered = "answered", Uncertain = "uncertain", Failed = "failed";
    private const int Remembered = 200;
    private static readonly TimeSpan Doubt = TimeSpan.FromSeconds(30), Forget = TimeSpan.FromHours(6), GoneFor = TimeSpan.FromSeconds(10);

    private readonly Lock _lock = new();
    private readonly List<Delivery> _all = [];

    public void Add(Delivery delivery)
    {
        lock (_lock)
        {
            _all.Add(delivery);
            if (_all.Count > Remembered) _all.RemoveAt(0);
            Tell(delivery, delivery.State, null);
        }
    }

    /// <summary>The phone asks again about a reply: it is told where it got to. False if nobody was following it.</summary>
    public bool Repeat(string clientId)
    {
        lock (_lock)
        {
            if (_all.Find(d => d.ClientId == clientId) is not { } delivery) return false;
            Tell(delivery, delivery.State, delivery.Words);
            return true;
        }
    }

    public void Fail(Delivery delivery, string words)
    {
        lock (_lock)
            if (delivery.State is Sent or Uncertain) Tell(delivery, Failed, words);
    }

    /// <summary>Looks at every reply that has not been answered yet.</summary>
    public void Look()
    {
        lock (_lock)
        {
            foreach (var delivery in _all)
                if (delivery.State is not (Answered or Failed) && time.GetUtcNow() - delivery.At < Forget) Look(delivery);
        }
    }

    private void Look(Delivery delivery)
    {
        if (index.Find(delivery.ChatId) is not { } chat)
        {
            LookForDoubts(delivery);
            return;
        }
        lock (chat.Gate)
        {
            var entry = chat.Entries.FindLast(e => IsIt(delivery, e));
            if (delivery.State is Sent or Uncertain)
            {
                if (entry is null && !IsInQueue(delivery, chat))
                {
                    LookForDoubts(delivery);
                    return;
                }
                Tell(delivery, Delivered, entry is null || delivery.Via != ReplyWays.Note || IsSame(entry.Text, delivery.Text)
                    ? null : $"È arrivato un testo un po' diverso: «{Words.Preview(OwnNote.Strip(entry.Text ?? ""), 300)}»");
            }
            if (entry is null) return; // still waiting for its turn
            if (delivery.State == Delivered && chat.LastClaudeOffset > entry.Offset) Tell(delivery, Working, null);
            if (chat.LastEnd is { } end && end.Offset > entry.Offset) TellEnd(delivery, end);
            else if (runs.Find(chat.Id) is null && live.Find(chat.Id) is null && time.GetUtcNow() - chat.UpdatedAt > GoneFor)
                Tell(delivery, Failed, "Il messaggio è arrivato, ma Claude si è chiuso prima di finire la risposta.");
        }
    }

    private void TellEnd(Delivery delivery, TurnEnd end)
    {
        switch (end.Outcome)
        {
            case TurnOutcome.Failed: Tell(delivery, Failed, Failures.Sentence(end.Error)); break;
            case TurnOutcome.Interrupted: Tell(delivery, Failed, "Il messaggio è arrivato, ma la risposta è stata interrotta sul PC."); break;
            default:
                var isOpenElsewhere = delivery.Run is { } run && live.Find(delivery.ChatId, run.Pid) is not null;
                Tell(delivery, Answered, isOpenElsewhere ? "Intanto questa chat è stata aperta sul PC: in quella finestra la risposta può mancare." : null);
                break;
        }
    }

    private void LookForDoubts(Delivery delivery)
    {
        if (delivery.Run?.Ended.IsCompleted == true) Tell(delivery, Failed, "Claude si è chiuso prima di ricevere il messaggio. Riprova.");
        else if (delivery.State == Sent && time.GetUtcNow() - delivery.At >= Doubt)
            Tell(delivery, Uncertain, "Non sono sicuro che il messaggio sia arrivato. Prima di mandarlo di nuovo, guarda la chat.");
    }

    /// <summary>A real message keeps the id that the bridge gave it; a note keeps the one that SendMessage gave.</summary>
    private static bool IsIt(Delivery delivery, Entry entry) => delivery.Via == ReplyWays.Note
        ? entry.Role == Transcript.Note && (delivery.NoteId is null ? entry.Offset >= delivery.From && IsSame(entry.Text, delivery.Text) : entry.NoteId == delivery.NoteId)
        : string.Equals(entry.Id, delivery.Id, StringComparison.OrdinalIgnoreCase);

    private static bool IsInQueue(Delivery delivery, Transcript chat) =>
        chat.Queue.Exists(q => q.Offset >= delivery.From && Plain(q.Text).Contains(Plain(Words.Cut(delivery.Text, Transcript.TextKept / 2)), StringComparison.Ordinal));

    private static bool IsSame(string? arrived, string sent) => arrived is not null && Plain(arrived) == Plain(Words.Cut(sent, Transcript.TextKept));

    private static string Plain(string text) => WebUtility.HtmlDecode(text).ReplaceLineEndings("\n").Trim();

    private void Tell(Delivery delivery, string state, string? words)
    {
        (delivery.State, delivery.Words) = (state, words);
        bus.Publish(new { type = "delivery", id = delivery.Id, clientId = delivery.ClientId, chatId = delivery.ChatId, state, text = words });
    }
}
