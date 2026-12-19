import Foundation

enum AgendaQueries {
    /// Items that start on the given day, earliest first.
    static func items(on day: Date, from all: [AgendaEntry], calendar: Calendar = .current) -> [AgendaEntry] {
        all.filter { calendar.isDate($0.start, inSameDayAs: day) }.sorted { $0.start < $1.start }
    }

    /// What the alarm call reads aloud.
    static func briefingText(for day: Date, from all: [AgendaEntry], calendar: Calendar = .current) -> String {
        let today = items(on: day, from: all, calendar: calendar).filter { !$0.done }
        guard !today.isEmpty else { return "Buongiorno! Oggi non hai impegni in agenda." }
        let count = today.count == 1 ? "un impegno" : "\(today.count) impegni"
        let lines = today.map { "Alle \(spokenTime($0.start, calendar: calendar)), \($0.title)\($0.priority ? ", importante" : "")." }
        return "Buongiorno! Oggi hai \(count). " + lines.joined(separator: " ")
    }

    /// "8 e 30", "15", "9 e 05" → read naturally by the Italian voice.
    static func spokenTime(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let h = c.hour ?? 0, m = c.minute ?? 0
        return m == 0 ? "\(h)" : String(format: "%d e %02d", h, m)
    }

    /// For the chat: same shape as the bridge's `agenda` field.
    static func bridgePayload(for day: Date, from all: [AgendaEntry], calendar: Calendar = .current) -> [[String: Any]] {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        return items(on: day, from: all, calendar: calendar).map {
            ["start": f.string(from: $0.start), "end": f.string(from: $0.end), "title": $0.title, "priority": $0.priority, "done": $0.done]
        }
    }
}
