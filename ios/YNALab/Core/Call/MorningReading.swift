import Foundation

/// The day in a few sentences, for the morning when the PC does not answer and the phone speaks by itself.
enum MorningReading {
    /// `agenda` as `AgendaStore.forClaude` gives it: "start" and "end" are local times without a zone.
    static func sentences(_ agenda: [JSONValue], now: Date, calendar: Calendar = .current) -> [String] {
        let today = agenda.compactMap(Event.init).filter { !$0.isDone && calendar.isDate($0.start, inSameDayAs: now) && ($0.end ?? $0.start) >= now }.sorted { $0.start < $1.start }
        var said = [greeting(calendar.component(.hour, from: now)), "Il PC non risponde, quindi ti leggo io la giornata."]
        guard !today.isEmpty else { return said + ["Oggi non hai impegni in agenda. Buona giornata."] }
        said.append(today.count == 1 ? "Oggi hai un impegno." : "Oggi hai \(count(today.count)) impegni.")
        for (index, event) in today.prefix(6).enumerated() {
            let when = event.start <= now ? "Adesso" : (index == 0 ? "" : index % 2 == 1 ? "Poi " : "Dopo, ") + time(event.start, calendar)
            said.append("\(capitalized(when)): \(event.title)\(event.isImportant ? ", è importante" : "").")
        }
        if today.count > 6 { said.append("Gli altri li trovi in agenda.") }
        return said + ["Buona giornata."]
    }

    private static func greeting(_ hour: Int) -> String { hour < 13 ? "Buongiorno." : hour < 18 ? "Buon pomeriggio." : "Buonasera." }

    /// "Alle 10 e 30", "all'una", "a mezzogiorno".
    static func time(_ date: Date, _ calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date), minute = calendar.component(.minute, from: date)
        let start = switch hour {
        case 0: "a mezzanotte"
        case 1: "all'una"
        case 12: "a mezzogiorno"
        default: "alle \(hour)"
        }
        return switch minute {
        case 0: start
        case 15: start + " e un quarto"
        case 30: start + " e mezza"
        default: start + " e \(minute)"
        }
    }

    private static func count(_ n: Int) -> String {
        ["due", "tre", "quattro", "cinque", "sei", "sette", "otto", "nove", "dieci"].indices.contains(n - 2)
            ? ["due", "tre", "quattro", "cinque", "sei", "sette", "otto", "nove", "dieci"][n - 2] : String(n)
    }

    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    private struct Event {
        let title: String
        let start: Date
        let end: Date?
        let isImportant: Bool
        let isDone: Bool

        init?(_ value: JSONValue) {
            guard let title = value["title"]?.string, let start = Self.date(value["start"]?.string) else { return nil }
            self.title = title
            self.start = start
            end = Self.date(value["end"]?.string)
            isImportant = value["priority"]?.bool ?? false
            isDone = value["done"]?.bool ?? false
        }

        /// "2026-12-22T15:00", also with seconds.
        private static func date(_ text: String?) -> Date? {
            guard let text else { return nil }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss"] {
                formatter.dateFormat = format
                if let date = formatter.date(from: text) { return date }
            }
            return try? Date(text, strategy: .iso8601)
        }
    }
}
