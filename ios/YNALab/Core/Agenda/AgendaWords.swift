import Foundation

/// Dates and lengths in Italian, as the user would say them.
enum AgendaWords {
    private static let italian = Locale(identifier: "it_IT")

    private static func style(_ calendar: Calendar) -> Date.FormatStyle { Date.FormatStyle(locale: italian, calendar: calendar, timeZone: calendar.timeZone) }

    /// "09:05"
    static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// "Lunedì 21 dicembre", with the year when it is another one.
    static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        var style = style(calendar).weekday(.wide).day().month(.wide)
        if !calendar.isDate(date, equalTo: now, toGranularity: .year) { style = style.year() }
        return date.formatted(style).firstUppercased
    }

    /// "oggi", "domani", "giovedì", "giovedì 7 gennaio"
    static func near(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        return switch days {
        case -1: "ieri"
        case 0: "oggi"
        case 1: "domani"
        case 2...6: date.formatted(style(calendar).weekday(.wide))
        default: day(date, now: now, calendar: calendar).lowercased()
        }
    }

    /// "domani alle 15:00", "giovedì tutto il giorno"
    static func when(_ start: Date, allDay: Bool, now: Date, calendar: Calendar = .current) -> String {
        near(start, now: now, calendar: calendar) + (allDay ? ", tutto il giorno" : " \(at(start, calendar: calendar))")
    }

    /// "alle 15:00", "all'una" is for the voice only.
    static func at(_ date: Date, calendar: Calendar = .current) -> String {
        calendar.component(.hour, from: date) == 1 ? "all'\(time(date, calendar: calendar))" : "alle \(time(date, calendar: calendar))"
    }

    static func count(_ number: Int) -> String {
        switch number {
        case 0: "nessun impegno"
        case 1: "un impegno"
        default: "\(number) impegni"
        }
    }

    /// "un'ora e mezza", "2 ore e 20 minuti", "45 minuti"
    static func length(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int((seconds / 60).rounded()))
        let hours = minutes / 60, rest = minutes % 60
        let words = hours == 1 ? "un'ora" : "\(hours) ore"
        if hours == 0 { return rest == 1 ? "un minuto" : "\(rest) minuti" }
        return switch rest {
        case 0: words
        case 15: "\(words) e un quarto"
        case 30: "\(words) e mezza"
        default: "\(words) e \(rest == 1 ? "un minuto" : "\(rest) minuti")"
        }
    }

    /// Until an appointment: rounded up, so that "tra un minuto" is never late. From two days on, minutes no longer count.
    static func until(_ date: Date, now: Date) -> String {
        let seconds = (date.timeIntervalSince(now) / 60).rounded(.up) * 60
        let hours = Int(seconds / 3600)
        guard hours >= 48 else { return "tra " + length(seconds) }
        let rest = hours % 24
        return "tra \(hours / 24) giorni" + (rest == 0 ? "" : rest == 1 ? " e un'ora" : " e \(rest) ore")
    }

    static func reminder(_ minutes: Int) -> String {
        switch minutes {
        case 0: "All'inizio"
        case 1440: "Il giorno prima"
        case let minutes where minutes % 1440 == 0: "\(minutes / 1440) giorni prima"
        default: "\(length(Double(minutes) * 60).firstUppercased) prima"
        }
    }

    /// Full names in the order of the week, Monday first.
    static let weekdays = [2: "lunedì", 3: "martedì", 4: "mercoledì", 5: "giovedì", 6: "venerdì", 7: "sabato", 1: "domenica"]
    static let week = [2, 3, 4, 5, 6, 7, 1]

    static func recurrence(_ recurrence: Recurrence?, now: Date = Now.date, calendar: Calendar = .current) -> String {
        guard let recurrence else { return "Mai" }
        let every = recurrence.every
        var words = switch recurrence.unit {
        case .day: every == 1 ? "Ogni giorno" : "Ogni \(every) giorni"
        case .month: every == 1 ? "Ogni mese" : "Ogni \(every) mesi"
        case .year: every == 1 ? "Ogni anno" : "Ogni \(every) anni"
        case .week:
            if every == 1, Set(recurrence.weekdays) == Set(2...6) { "Nei giorni feriali" } else {
                (every == 1 ? (recurrence.weekdays.isEmpty ? "Ogni settimana" : "Ogni") : "Ogni \(every) settimane" + (recurrence.weekdays.isEmpty ? "" : ","))
                    + (recurrence.weekdays.isEmpty ? "" : " " + list(week.filter(recurrence.weekdays.contains).compactMap { weekdays[$0] }))
            }
        }
        if let until = recurrence.until { words += ", fino al \(until.formatted(style(calendar).day().month(.wide)))" }
        return words
    }

    /// "a, b e c"
    static func list(_ words: [String]) -> String {
        guard words.count > 1, let last = words.last else { return words.first ?? "" }
        return words.dropLast().joined(separator: ", ") + " e " + last
    }
}

extension String {
    var firstUppercased: String { prefix(1).uppercased() + dropFirst() }
}
