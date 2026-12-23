import Foundation

/// An appointment written the way it is said: "dentista giovedì alle 15".
struct QuickEntry: Equatable {
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var recurrence: Recurrence?
    /// Minutes before.
    var reminder: Int?

    /// `day`: the one on the page, for words that name no day.
    init?(_ text: String, now: Date, day: Date? = nil, calendar: Calendar = .current) {
        var reader = Reader(text, now: now, onPage: day, calendar: calendar)
        guard let read = reader.read() else { return nil }
        self = read
    }

    init(title: String, start: Date, end: Date, allDay: Bool = false, recurrence: Recurrence? = nil, reminder: Int? = nil) {
        self.title = title
        self.start = start
        self.end = end
        self.allDay = allDay
        self.recurrence = recurrence
        self.reminder = reminder
    }

    /// "Dentista, giovedì 24 alle 15:00"
    func preview(now: Date, calendar: Calendar = .current) -> String {
        var words = "\(title), \(AgendaWords.when(start, allDay: allDay, now: now, calendar: calendar))"
        if !allDay, end.timeIntervalSince(start) != 3600 { words += "–\(AgendaWords.time(end, calendar: calendar))" }
        if let recurrence { words += ", \(AgendaWords.recurrence(recurrence, now: now, calendar: calendar).firstLowercased)" }
        if let reminder { words += ", avviso \(AgendaWords.reminder(reminder).firstLowercased)" }
        return words
    }
}

extension String {
    var firstLowercased: String { prefix(1).lowercased() + dropFirst() }
}

/// Finds the pieces that say when, takes them out, and what is left is the title.
private struct Reader {
    private struct Clock { var hour: Int, minute: Int }
    private struct Found {
        let groups: [String?]
        subscript(_ i: Int) -> String? { groups[i] }
    }

    private let text: String
    /// Lower case and without accents, one letter for each letter of `text`.
    private let folded: String
    private let now: Date
    private let onPage: Date?
    private let calendar: Calendar
    private var cuts: [NSRange] = []

    private static let days = ["lunedi": 2, "martedi": 3, "mercoledi": 4, "giovedi": 5, "venerdi": 6, "sabato": 7, "domenica": 1]
    private static let months = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"]
    private static let numbers = ["un": 1, "una": 1, "un'": 1, "due": 2, "tre": 3, "quattro": 4, "cinque": 5, "sei": 6, "sette": 7, "otto": 8, "nove": 9, "dieci": 10,
                                  "undici": 11, "dodici": 12, "quindici": 15, "venti": 20, "trenta": 30]
    private static let number = "(\\d{1,3}|un'|una|un|due|tre|quattro|cinque|sei|sette|otto|nove|dieci|undici|dodici|quindici|venti|trenta)"
    private static let day = "(lunedi|martedi|mercoledi|giovedi|venerdi|sabato|domenica)"
    private static let hour = "(?:(\\d{1,2})(?:[:.](\\d{2})| e (mezza|un quarto|tre quarti|\\d{1,2}))?"
        + "|(mezzogiorno|mezzanotte|una|due|tre|quattro|cinque|sei|sette|otto|nove|dieci|undici|dodici))"

    init(_ text: String, now: Date, onPage: Date?, calendar: Calendar) {
        self.text = text.precomposedStringWithCanonicalMapping
        self.now = now
        self.onPage = onPage
        self.calendar = calendar
        folded = String(self.text.map { letter in
            switch letter {
            case "’", "‘": "'"
            default:
                String(letter).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "it_IT")).first.flatMap {
                    String($0).utf16.count == String(letter).utf16.count ? $0 : nil
                } ?? letter
            }
        })
    }

    private mutating func take(_ pattern: String) -> Found? {
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: folded, range: NSRange(folded.startIndex..., in: folded)) else { return nil }
        cuts.append(match.range)
        return Found(groups: (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: folded).map { String(folded[$0]) } })
    }

    private func has(_ pattern: String) -> Bool { folded.range(of: pattern, options: .regularExpression) != nil }
    private func number(_ word: String?) -> Int { word.flatMap { Int($0) ?? Self.numbers[$0] } ?? 1 }
    private func add(_ days: Int, to date: Date) -> Date { calendar.date(byAdding: .day, value: days, to: date) ?? date }

    /// Days until the next such weekday, today included.
    private func distance(to weekday: Int) -> Int { (weekday - calendar.component(.weekday, from: now) + 7) % 7 }

    /// The four groups from `first` are the ones of `hour`.
    private func clock(_ found: Found, _ first: Int, isExact: Bool) -> Clock? {
        var hour: Int, minute = 0
        let word = found[first + 3]
        if let word {
            hour = ["mezzogiorno": 12, "mezzanotte": 0][word] ?? number(word)
        } else {
            hour = number(found[first])
            if let digits = found[first + 1] { minute = Int(digits) ?? 0 } else if let words = found[first + 2] {
                minute = ["mezza": 30, "un quarto": 15, "tre quarti": 45][words] ?? Int(words) ?? 0
            }
        }
        guard hour <= 24, minute <= 59 else { return nil }
        if word != "mezzanotte" {
            if hour < 12, has("\\b(pomeriggio|sera|stasera)\\b") { hour += 12 }
            // "Alle 3" is in the afternoon, unless the words say otherwise.
            else if !isExact, (1...6).contains(hour), !has("\\b(mattina|stamattina|notte|stanotte)\\b") { hour += 12 }
        }
        return Clock(hour: hour % 24, minute: minute)
    }

    mutating func read() -> QuickEntry? {
        let today = calendar.startOfDay(for: now)
        var day: Date?, time: Clock?, end: Clock?, recurrence: Recurrence?, reminder: Int?, moment: Date?

        if let m = take("\\b(?:ricordamelo|avvisami|promemoria) \(Self.number) ?(minut[oi]|or[ae]|giorn[oi]) prima\\b") {
            reminder = number(m[1]) * (["m": 1, "o": 60, "g": 1440][m[2]?.prefix(1).description ?? ""] ?? 1)
        }
        if let m = take("\\b(?:tra|fra) (?:\(Self.number) ?(minut[oi]|or[ae]|giorn[oi]|settiman[ae])|(mezz'?ora))\\b") {
            let many = number(m[1])
            switch m[3] == nil ? m[2]?.first : "h" {
            case "h": moment = now.addingTimeInterval(1800)
            case "m": moment = now.addingTimeInterval(Double(many) * 60)
            case "o": moment = now.addingTimeInterval(Double(many) * 3600)
            case "g": day = add(many, to: today)
            default: day = add(many * 7, to: today)
            }
        }
        if let m = take("\\bogni (giorno|settimana|mese|anno|lunedi|martedi|mercoledi|giovedi|venerdi|sabato|domenica)(?: e \(Self.day))?\\b") {
            if let first = m[1].flatMap({ Self.days[$0] }) {
                let all = [first] + [m[2].flatMap { Self.days[$0] }].compactMap(\.self)
                recurrence = Recurrence(.week, weekdays: all.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 })
                day = add(all.map(distance).min() ?? 0, to: today)
            } else {
                recurrence = Recurrence(["giorno": .day, "settimana": .week, "mese": .month, "anno": .year][m[1] ?? ""] ?? .day)
            }
        }
        if day == nil, moment == nil {
            if let m = take("\\b(dopodomani|domani|oggi|stasera|stamattina|stanotte)\\b") {
                day = add(["dopodomani": 2, "domani": 1][m[1] ?? ""] ?? 0, to: today)
            } else if let date = readDate(today) {
                day = date
            } else if let m = take("\\b\(Self.day)( prossimo| prossima)?\\b"), let weekday = m[1].flatMap({ Self.days[$0] }) {
                let days = distance(to: weekday)
                day = add(days == 0 ? 7 : days, to: today)
            }
        }
        if day == nil, moment == nil, let onPage, onPage > today { day = calendar.startOfDay(for: onPage) }
        let part = take("\\b(?:di |del |nel |in |la |alla )?(mattina|pomeriggio|sera)\\b")?[1]
        if let m = take("\\bdall[ea'] ?(?:ore )?\(Self.hour) all[ea'] ?\(Self.hour)") {
            time = clock(m, 1, isExact: m[2] != nil)
            end = clock(m, 5, isExact: m[6] != nil)
            if let from = time, let to = end, (to.hour, to.minute) < (from.hour, from.minute) { end?.hour = (to.hour + 12) % 24 }
        } else if let m = take("\\b(?:all[ea'] ?(?:ore )?|ore |a (?=mezz))\(Self.hour)(?![\\d/])") {
            time = clock(m, 1, isExact: m[2] != nil || m[1]?.hasPrefix("0") ?? false)
            if time == nil { cuts.removeLast() }
        } else if let m = take("(?<![\\d/])([01]?\\d|2[0-3]):([0-5]\\d)\\b") {
            time = Clock(hour: number(m[1]), minute: Int(m[2] ?? "") ?? 0)
        }
        if time == nil, let part { time = Clock(hour: ["mattina": 9, "pomeriggio": 15, "sera": 20][part] ?? 9, minute: 0) }
        if time == nil, has("\\bstasera\\b") { time = Clock(hour: 20, minute: 0) }

        guard let title = title() else { return nil }
        if let moment {
            let start = Date(timeIntervalSinceReferenceDate: (moment.timeIntervalSinceReferenceDate / 60).rounded() * 60)
            return QuickEntry(title: title, start: start, end: start.addingTimeInterval(3600), recurrence: recurrence, reminder: reminder)
        }
        guard let time else {
            let start = day ?? today
            return QuickEntry(title: title, start: start, end: add(1, to: start), allDay: true, recurrence: recurrence, reminder: reminder)
        }
        func at(_ clock: Clock, _ day: Date) -> Date { calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: day) ?? day }
        var start = at(time, day ?? today)
        if start <= now {
            if let recurrence { start = recurrence.starts(from: start, in: DateInterval(start: now, duration: 370 * 86400), calendar: calendar).first ?? start }
            else if day == nil { start = at(time, add(1, to: today)) }
        }
        var finish = end.map { at($0, start) } ?? start.addingTimeInterval(3600)
        if finish <= start { finish = add(1, to: finish) }
        return QuickEntry(title: title, start: start, end: finish, recurrence: recurrence, reminder: reminder)
    }

    /// "il 5 gennaio", "5/1", "24 dicembre 2027". A date that does not exist stays in the title.
    private mutating func readDate(_ today: Date) -> Date? {
        let names = Self.months.joined(separator: "|")
        guard let m = take("\\b(?:il |l')?(\\d{1,2})(?:º|°)? (\(names))(?: (\\d{4}))?\\b") ?? take("\\b(?:il )?(\\d{1,2})/(\\d{1,2})(?:/(\\d{4}))?\\b") else { return nil }
        let month = m[2].flatMap { Self.months.firstIndex(of: $0).map { $0 + 1 } ?? Int($0) } ?? 0
        let year = m[3].flatMap { Int($0) }
        func date(_ year: Int) -> Date? {
            let parts = DateComponents(year: year, month: month, day: number(m[1]))
            guard let date = calendar.date(from: parts), calendar.dateComponents([.year, .month, .day], from: date) == parts else { return nil }
            return date
        }
        let thisYear = calendar.component(.year, from: now)
        let found = year.map(date) ?? date(thisYear).flatMap { $0 >= today ? $0 : date(thisYear + 1) }
        if found == nil { cuts.removeLast() }
        return found
    }

    private func title() -> String? {
        let whole = text as NSString
        var words = ""
        var at = 0
        for cut in cuts.sorted(by: { $0.location < $1.location }) {
            if cut.location > at { words += whole.substring(with: NSRange(location: at, length: cut.location - at)) }
            at = max(at, cut.location + cut.length)
        }
        words += whole.substring(from: min(at, whole.length))
        words = words.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:-"))
            .replacingOccurrences(of: "^(?:ricordami di|ricordami che|ricordami|ho|devo) ", with: "", options: [.regularExpression, .caseInsensitive])
        return words.isEmpty ? nil : words.firstUppercased
    }
}
