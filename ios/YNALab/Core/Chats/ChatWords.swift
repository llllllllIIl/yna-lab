import Foundation

/// The chats and their news in words: what they are doing, since when, what they did.
enum ChatWords {
    private static let italian = Locale(identifier: "it_IT")

    // MARK: A chat

    /// The second line in the list.
    static func state(_ chat: PCChat, now: Date) -> String {
        switch chat.state {
        case .working: "Sta lavorando \(since(chat.since, now: now))"
        case .needsApproval: "Aspetta il tuo permesso"
        case .asks: hasPictures(chat) ? toSee(chat.images) : "Ti ha fatto una domanda"
        case .done, .closed:
            if hasPictures(chat) { toSee(chat.images) } else if chat.unread { "Ha finito, da leggere" } else { chat.state == .done ? "In pausa" : "Finita" }
        }
    }

    /// Under the title of its page.
    static func header(_ chat: PCChat, now: Date) -> String {
        switch chat.state {
        case .working: "Sta lavorando \(since(chat.since, now: now))"
        case .needsApproval: "Aspetta il tuo permesso"
        case .asks: "Ti ha fatto una domanda \(ago(chat.since, now: now))"
        case .done, .closed: "Ha finito \(ago(chat.updatedAt, now: now))"
        }
    }

    /// The whole row in one sentence, for VoiceOver.
    static func spoken(_ chat: PCChat, now: Date) -> String {
        var parts = [chat.title, state(chat, now: now)]
        if let question = question(chat) { parts.append(question) }
        if chat.unread { parts.append("da leggere") }
        parts.append(ago(chat.updatedAt, now: now))
        return parts.joined(separator: ", ")
    }

    /// Something was made and the user has not seen it yet.
    static func hasPictures(_ chat: PCChat) -> Bool { chat.unread && chat.images > 0 && !chat.thumbnails.isEmpty }

    static func question(_ chat: PCChat) -> String? { chat.state == .asks ? chat.question?.items.first?.text : nil }

    static func toSee(_ images: Int) -> String { images == 1 ? "Un'immagine da vedere" : "\(images) immagini da vedere" }

    static func work(_ work: ChatMessage.Work, images: Int) -> String {
        let time = work.seconds < 60 ? "\(max(1, work.seconds)) secondi" : length(work.seconds)
        let result = switch images {
        case 0: work.tools == 1 ? "un passaggio" : "\(work.tools) passaggi"
        case 1: "un'immagine"
        default: "\(images) immagini"
        }
        return images == 0 && work.tools == 0 ? "Ha lavorato \(time)" : "Ha lavorato \(time), \(result)"
    }

    // MARK: News

    struct News: Equatable { let title, text, key: String }

    static func news(_ notice: ChatNotice) -> News {
        let chat = notice.chat.title
        return switch notice.kind {
        case .images: News(title: "\(chat) ha finito", text: toSee(max(1, notice.images.count)), key: "Apri")
        case .question: News(title: "\(chat) chiede", text: "«\(notice.text)»", key: "Rispondi")
        case .approval: News(title: "\(chat) aspetta il tuo permesso", text: notice.text, key: "Apri")
        case .failed: News(title: "\(chat) si è fermata", text: notice.text, key: "Apri")
        case .done: News(title: "\(chat) ha finito", text: notice.text, key: "Apri")
        }
    }

    // MARK: Time

    /// "da 4 minuti"
    static func since(_ date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        return seconds < 60 ? "da poco" : "da \(length(seconds))"
    }

    /// "2 minuti fa"
    static func ago(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return "adesso" }
        if seconds < 3600 || calendar.isDate(date, inSameDayAs: now) { return "\(length(seconds)) fa" }
        if isYesterday(date, now, calendar) { return "ieri alle \(clock(date, calendar))" }
        return day(date, now, calendar, short: false)
    }

    /// At the end of a row: "2 min", "08:12", "ieri", "lunedì", "14 dic".
    static func short(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return "ora" }
        if seconds < 3600 { return "\(seconds / 60) min" }
        if calendar.isDate(date, inSameDayAs: now) { return clock(date, calendar) }
        if isYesterday(date, now, calendar) { return "ieri" }
        return day(date, now, calendar, short: true)
    }

    /// Between messages of different days: "Oggi", "Ieri", "lunedì 14 dicembre".
    static func heading(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Oggi" }
        if isYesterday(date, now, calendar) { return "Ieri" }
        var style = Date.FormatStyle(locale: italian, calendar: calendar, timeZone: calendar.timeZone).weekday(.wide).day().month(.wide)
        if !calendar.isDate(date, equalTo: now, toGranularity: .year) { style = style.year() }
        return date.formatted(style)
    }

    /// "4 minuti", "un'ora", "3 giorni"
    private static func length(_ seconds: Int) -> String {
        switch seconds {
        case ..<120: "un minuto"
        case ..<3600: "\(seconds / 60) minuti"
        case ..<7200: "un'ora"
        case ..<86400: "\(seconds / 3600) ore"
        case ..<172_800: "un giorno"
        default: "\(seconds / 86400) giorni"
        }
    }

    private static func isYesterday(_ date: Date, _ now: Date, _ calendar: Calendar) -> Bool {
        calendar.date(byAdding: .day, value: -1, to: now).map { calendar.isDate(date, inSameDayAs: $0) } ?? false
    }

    private static func clock(_ date: Date, _ calendar: Calendar) -> String {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0)
    }

    private static func day(_ date: Date, _ now: Date, _ calendar: Calendar, short: Bool) -> String {
        var style = Date.FormatStyle(locale: italian, calendar: calendar, timeZone: calendar.timeZone)
        if short, now.timeIntervalSince(date) < 6 * 86400 { return date.formatted(style.weekday(.wide)) }
        style = short ? style.day().month(.abbreviated) : style.day().month(.wide)
        if !calendar.isDate(date, equalTo: now, toGranularity: .year) { style = style.year() }
        return short ? date.formatted(style) : "il \(date.formatted(style))"
    }
}
