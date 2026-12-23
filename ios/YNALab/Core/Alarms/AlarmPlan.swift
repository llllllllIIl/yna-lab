import Foundation

/// When alarms ring, and what must be put right in the system.
enum AlarmPlan {
    /// Next time it rings strictly after `now`.
    static func next(hour: Int, minute: Int, weekdays: [Int], after now: Date, calendar: Calendar = .current) -> Date? {
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                  let candidate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day), candidate > now else { continue }
            if weekdays.isEmpty || weekdays.contains(calendar.component(.weekday, from: candidate)) { return candidate }
        }
        return nil
    }

    static func next(_ alarm: AlarmSpec, after now: Date, calendar: Calendar = .current) -> Date? {
        next(hour: alarm.hour, minute: alarm.minute, weekdays: alarm.weekdays, after: now, calendar: calendar)
    }

    enum Fix: Equatable {
        /// Rings once, and it has.
        case switchOff(UUID)
        /// The system does not have it, or has an old version.
        case schedule(UUID)
        /// It has rung and rings again another day.
        case moveOn(UUID)
        /// In the system, but nobody's.
        case cancel(UUID)
        /// In the system, and lost here.
        case adopt(UUID)
    }

    /// What to do with the ones that the system has and nobody knows here.
    enum Strays { case cancel, adopt, leave }

    /// - system: what iOS will ring; alerting: what is ringing now; others: snoozes and tests.
    static func fixes(_ alarms: [AlarmSpec], system: Set<UUID>, alerting: Set<UUID>, others: Set<UUID>, now: Date, all: Bool, strays: Strays = .cancel) -> [Fix] {
        var fixes: [Fix] = []
        for alarm in alarms where alarm.enabled && !alerting.contains(alarm.nameInSystem) {
            let isThere = system.contains(alarm.nameInSystem)
            let hasRung = alarm.scheduledFor.map { $0 <= now }
            if alarm.weekdays.isEmpty, !isThere, hasRung ?? true { fixes.append(.switchOff(alarm.id)) }
            else if !isThere || all { fixes.append(.schedule(alarm.id)) }
            else if hasRung ?? true { fixes.append(.moveOn(alarm.id)) }
        }
        let known = Set(alarms.filter(\.enabled).map(\.nameInSystem)).union(others).union(alerting)
        let unknown = system.subtracting(known).sorted { $0.uuidString < $1.uuidString }
        return switch strays {
        case .cancel: fixes + unknown.map(Fix.cancel)
        case .adopt: fixes + unknown.map(Fix.adopt)
        case .leave: fixes
        }
    }

    /// The alarm that rang in the last ten minutes: if "Rispondi" did not work, the app still offers the morning.
    static func justRang(_ alarms: [AlarmSpec], now: Date) -> AlarmSpec? {
        alarms.filter { $0.enabled && isRecent($0.scheduledFor, now: now) }.max { ($0.scheduledFor ?? .distantPast) < ($1.scheduledFor ?? .distantPast) }
    }

    /// An answer older than this belongs to another morning.
    static func isRecent(_ date: Date?, now: Date) -> Bool { date.map { $0 <= now && now.timeIntervalSince($0) <= 600 } ?? false }

    // MARK: The night

    /// The twelve hours before an alarm: where now is, 0…1.
    static func night(until alarm: Date, now: Date) -> Double { min(1, max(0, 1 - alarm.timeIntervalSince(now) / 43200)) }

    /// The even hours inside those twelve hours, with their place, 0…1.
    static func hours(before alarm: Date, calendar: Calendar = .current) -> [(hour: Int, place: Double)] {
        let start = alarm.addingTimeInterval(-43200)
        return (0...13).compactMap { offset in
            guard let day = calendar.dateInterval(of: .hour, for: start)?.start else { return nil }
            let date = day.addingTimeInterval(Double(offset) * 3600)
            let place = date.timeIntervalSince(start) / 43200, hour = calendar.component(.hour, from: date)
            return hour % 2 == 0 && (0.02...0.98).contains(place) ? (hour, place) : nil
        }
    }
}

enum AlarmWords {
    /// "giorni feriali", "sabato e domenica", "lunedì e giovedì", "una volta".
    static func days(_ weekdays: [Int]) -> String {
        let days = AgendaWords.week.filter(weekdays.contains)
        switch Set(days) {
        case []: return "una volta"
        case Set(1...7): return "ogni giorno"
        case Set(2...6): return "giorni feriali"
        default:
            let names = days.compactMap { AgendaWords.weekdays[$0] }
            return names.count <= 3 ? AgendaWords.list(names) : names.map { String($0.prefix(3)) }.joined(separator: ", ")
        }
    }

    /// "Lavoro, giorni feriali".
    static func line(_ alarm: AlarmSpec) -> String {
        alarm.label.isEmpty ? days(alarm.weekdays).firstUppercased : "\(alarm.label), \(days(alarm.weekdays))"
    }

    static func time(hour: Int, minute: Int) -> String { String(format: "%02d:%02d", hour, minute) }

    /// Numbers and units, the two that count: "8 ore 12 min", "2 giorni 3 ore".
    static func countdown(to date: Date, now: Date) -> [(number: String, unit: String)] {
        let minutes = max(0, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        let days = minutes / 1440, hours = minutes / 60 % 24, rest = minutes % 60
        func part(_ n: Int, _ one: String, _ many: String) -> [(number: String, unit: String)] { n == 0 ? [] : [(String(n), n == 1 ? one : many)] }
        if days > 0 { return part(days, "giorno", "giorni") + part(hours, "ora", "ore") }
        if hours > 0 { return part(hours, "ora", "ore") + part(rest, "min", "min") }
        return [(String(max(1, rest)), "min")]
    }

    /// "domani alle 07:30".
    static func when(_ date: Date, now: Date) -> String { "\(AgendaWords.near(date, now: now)) \(AgendaWords.at(date))" }
}
