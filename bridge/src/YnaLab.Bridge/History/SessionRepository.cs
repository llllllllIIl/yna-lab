using YnaLab.Bridge.Chats;

namespace YnaLab.Bridge.History;

public sealed record ChatLine(string Role, string Text, DateTimeOffset Timestamp);

public sealed record SessionSummary(string Id, string Cwd, string Title, DateTimeOffset UpdatedAt, int MessageCount);

public sealed record SessionDetail(SessionSummary Summary, IReadOnlyList<ChatLine> Messages);

/// <summary>
/// The sessions of Claude Code as app 1.0 knows them: also the calls, and only what the user and Claude said.
/// </summary>
internal sealed class SessionRepository(ChatIndex index)
{
    /// <summary>While the PC's chats are read for the first time, what is ready is better than no answer.</summary>
    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(8);

    public static bool IsValidId(string id) => Guid.TryParse(id, out _);

    public async Task<IReadOnlyList<SessionSummary>> ListAsync(int limit, CancellationToken ct = default)
    {
        await index.RefreshAsync(Patience, ct);
        return [.. index.Chats.OrderByDescending(c => c.WrittenUtc).Select(SummaryOf).OfType<SessionSummary>().Take(Math.Clamp(limit, 1, 200))];
    }

    public async Task<SessionDetail?> GetAsync(string id, CancellationToken ct = default)
    {
        await index.RefreshAsync(Patience, ct);
        return index.Find(id) is { } chat && SummaryOf(chat) is { } summary ? new SessionDetail(summary, LinesOf(chat, _ => true, int.MaxValue)) : null;
    }

    public async Task<string?> CwdOfAsync(string id, CancellationToken ct = default)
    {
        await index.RefreshAsync(Patience, ct);
        return index.Find(id)?.Folder;
    }

    /// <summary>The last things said between two moments in each session, the session that ended first in front.</summary>
    public async Task<IReadOnlyList<SessionDetail>> BetweenAsync(DateTimeOffset from, DateTimeOffset to, int most, CancellationToken ct = default)
    {
        await index.RefreshAsync(Patience, ct);
        List<SessionDetail> sessions = [];
        foreach (var chat in index.Chats)
            if (LinesOf(chat, e => e.At >= from && e.At < to, most) is { Count: > 0 } lines && SummaryOf(chat) is { } summary)
                sessions.Add(new SessionDetail(summary, lines));
        return [.. sessions.OrderBy(s => s.Messages[^1].Timestamp)];
    }

    private static SessionSummary? SummaryOf(Transcript chat)
    {
        lock (chat.Gate)
        {
            var said = chat.Entries.Where(IsSaid).ToList();
            return said.Count == 0 ? null : new SessionSummary(chat.Id, chat.Folder ?? "", chat.Title ?? "", said.Max(e => e.At), said.Count);
        }
    }

    private static List<ChatLine> LinesOf(Transcript chat, Func<Entry, bool> which, int most)
    {
        List<(Entry Entry, string? Text)> taken;
        lock (chat.Gate) taken = [.. chat.Entries.Where(e => IsSaid(e) && which(e)).TakeLast(most).Select(e => (e, e.IsWhole ? e.Text : null))];
        using var file = new TranscriptTexts(chat);
        return [.. taken.Select(t => new ChatLine(t.Entry.Role == Transcript.User ? "user" : "assistant", t.Text ?? file.Read(t.Entry), t.Entry.At))];
    }

    /// <summary>App 1.0 knows neither the notes between chats nor the messages made only of pictures.</summary>
    private static bool IsSaid(Entry entry) => entry.Role != Transcript.Note && entry.FullLength > 0;
}
