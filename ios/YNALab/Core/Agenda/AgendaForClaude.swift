import Foundation

/// What Claude reads and changes in the agenda during a call (docs/api.md, "phone_request").
extension AgendaStore {
    /// The appointments Claude knows from the start of a call: today and the six days after.
    func forClaude(now: Date) -> [JSONValue] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let range = DateInterval(start: today, end: calendar.date(byAdding: .day, value: 7, to: today) ?? today.addingTimeInterval(7 * 86400))
        return ownEvents(in: range).prefix(60).map { ClaudeAgenda.event($0, isWhole: false, calendar: calendar) }
    }

    private func ownEvents(in range: DateInterval) -> [AgendaEvent] { AgendaQueries.events(entries, in: range, calendar: .current) }

    /// agenda_list, agenda_add, agenda_update, agenda_delete.
    func perform(_ op: String, _ args: JSONValue) throws -> JSONValue {
        let calendar = Calendar.current
        switch op {
        case "agenda_list":
            let range = try ClaudeAgenda.range(args, now: Now.date, calendar: calendar)
            return ["events": .array(ownEvents(in: range).prefix(200).map { ClaudeAgenda.event($0, isWhole: true, calendar: calendar) })]
        case "agenda_add":
            let entry = try ClaudeAgenda.new(args, calendar: calendar)
            try saving { try put(entry) }
            if !entry.plan.reminders.isEmpty { askForReminders() }
            tell("\(entry.title), \(AgendaWords.when(entry.start, allDay: entry.plan.allDay, now: Now.date))", "Aggiunto da Claude", undo: { try $0.delete(entry.id) })
            return ["id": .string(entry.id.uuidString.lowercased())]
        case "agenda_update":
            let (event, old) = try find(args)
            let new = try ClaudeAgenda.changed(old, event, args, calendar: calendar)
            let before = entries
            try saving {
                if let done = args["done"]?.bool, done != event.done { setDone(event, done) }
                if new != ClaudeAgenda.day(old, event) { try change(event, to: new, scope: args.isOneDay ? .onlyThis : .all) }
            }
            if new.plan.reminders != old.plan.reminders { askForReminders() }
            tell("\(new.title), \(AgendaWords.when(new.start, allDay: new.plan.allDay, now: Now.date))", "Cambiato da Claude", undo: { $0.putBack(before) })
            return [:]
        case "agenda_delete":
            let (event, _) = try find(args)
            remove(event, scope: args.isOneDay ? .onlyThis : .all)
            return [:]
        default: throw PhoneActionError.invalid
        }
    }

    private func find(_ args: JSONValue) throws -> (AgendaEvent, AgendaEntry) {
        guard let text = args["id"]?.string else { throw PhoneActionError.invalid }
        let parts = text.split(separator: "@").map(String.init)
        guard let entry = entry(parts.first.flatMap(UUID.init(uuidString:))) else { throw PhoneActionError.notFound }
        let calendar = Calendar.current
        if parts.count == 2 {
            guard let day = ClaudeAgenda.date(parts[1], calendar)?.date,
                  let event = AgendaQueries.events([entry], in: AgendaQueries.day(day, calendar: calendar), calendar: calendar).first else { throw PhoneActionError.notFound }
            return (event, entry)
        }
        return (AgendaEvent(entry: entry.id, title: entry.title, start: entry.start, end: entry.end, isAllDay: entry.plan.allDay, priority: entry.priority,
                            done: entry.done, notes: entry.notes, repeats: entry.plan.recurrence != nil), entry)
    }

    private func saving(_ work: () throws -> Void) throws {
        do { try work() } catch { throw PhoneActionError.failed }
    }
}

private extension JSONValue {
    /// The id names one day of a repeated appointment.
    var isOneDay: Bool { self["id"]?.string?.contains("@") ?? false }
}

/// Appointments written as in docs/api.md: local times without a zone, a whole day as its date only.
enum ClaudeAgenda {
    static func event(_ event: AgendaEvent, isWhole: Bool, calendar: Calendar) -> JSONValue {
        let id = (event.entry?.uuidString.lowercased() ?? "") + (event.repeats ? "@\(text(event.start, isDay: true, calendar))" : "")
        var fields: [String: JSONValue] = [
            "id": .string(id), "title": .string(event.title), "start": .string(text(event.start, isDay: event.isAllDay, calendar)),
            "end": .string(text(event.end, isDay: event.isAllDay, calendar)), "priority": .bool(event.priority), "done": .bool(event.done),
        ]
        if isWhole { fields["notes"] = .string(event.notes) }
        return .object(fields)
    }

    static func text(_ date: Date, isDay: Bool, _ calendar: Calendar) -> String {
        let p = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let day = String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
        return isDay ? day : day + String(format: "T%02d:%02d", p.hour ?? 0, p.minute ?? 0)
    }

    /// "2026-12-23", "2026-12-23T15:00", also with seconds; a zone at the end is not accepted.
    static func date(_ text: String, _ calendar: Calendar) -> (date: Date, isDay: Bool)? {
        guard let match = text.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::\d{2})?)?/) else { return nil }
        var parts = DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3))
        let isDay = match.4 == nil
        if let hour = match.4.flatMap({ Int($0) }), let minute = match.5.flatMap({ Int($0) }) {
            guard hour < 24, minute < 60 else { return nil }
            parts.hour = hour
            parts.minute = minute
        }
        guard let date = calendar.date(from: parts), calendar.dateComponents([.year, .month, .day], from: date) == DateComponents(year: parts.year, month: parts.month, day: parts.day)
        else { return nil }
        return (date, isDay)
    }

    static func range(_ args: JSONValue, now: Date, calendar: Calendar) throws -> DateInterval {
        func day(_ name: String) throws -> Date? {
            guard let text = args[name]?.string else { return nil }
            guard let date = date(text, calendar)?.date else { throw PhoneActionError.invalid }
            return calendar.startOfDay(for: date)
        }
        let from = try day("from") ?? calendar.startOfDay(for: now)
        let last = try day("to") ?? from
        guard let end = calendar.date(byAdding: .day, value: 1, to: last), end > from, end.timeIntervalSince(from) < 400 * 86400 else { throw PhoneActionError.invalid }
        return DateInterval(start: from, end: end)
    }

    static func new(_ args: JSONValue, calendar: Calendar) throws -> AgendaEntry {
        guard let text = args["start"]?.string, let (start, isDay) = date(text, calendar) else { throw PhoneActionError.invalid }
        var entry = AgendaEntry(title: try title(args), start: start, end: start.addingTimeInterval(3600))
        entry.plan.allDay = isDay
        entry.end = try end(args, start: start, isDay: isDay, normal: isDay ? 86400 : 3600, calendar)
        entry.priority = args["priority"]?.bool ?? false
        entry.notes = String((args["notes"]?.string ?? "").prefix(4000))
        entry.plan.reminders = try reminder(args) ?? []
        return entry
    }

    /// The appointment as it is on the day of `event`.
    static func day(_ entry: AgendaEntry, _ event: AgendaEvent) -> AgendaEntry {
        var entry = entry
        entry.start = event.start
        entry.end = event.end
        return entry
    }

    /// Only the fields that Claude sent. Moving the start moves the end too.
    static func changed(_ old: AgendaEntry, _ event: AgendaEvent, _ args: JSONValue, calendar: Calendar) throws -> AgendaEntry {
        var new = day(old, event)
        if args["title"] != nil { new.title = try title(args) }
        let length = new.end.timeIntervalSince(new.start)
        if let text = args["start"]?.string {
            guard let (start, isDay) = date(text, calendar) else { throw PhoneActionError.invalid }
            new.start = start
            new.end = start.addingTimeInterval(isDay == new.plan.allDay ? length : isDay ? 86400 : 3600)
            new.plan.allDay = isDay
        }
        if args["end"] != nil { new.end = try end(args, start: new.start, isDay: new.plan.allDay, normal: length, calendar) }
        if let priority = args["priority"]?.bool { new.priority = priority }
        if let notes = args["notes"]?.string { new.notes = String(notes.prefix(4000)) }
        if let reminders = try reminder(args) { new.plan.reminders = reminders }
        return new
    }

    private static func title(_ args: JSONValue) throws -> String {
        let title = (args["title"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw PhoneActionError.invalid }
        return String(title.prefix(200))
    }

    private static func end(_ args: JSONValue, start: Date, isDay: Bool, normal: TimeInterval, _ calendar: Calendar) throws -> Date {
        guard let text = args["end"]?.string else { return start.addingTimeInterval(normal) }
        guard let (last, endIsDay) = date(text, calendar) else { throw PhoneActionError.invalid }
        var end = last
        // A whole day ends where the next one begins: "from the 3rd to the 3rd" is one day.
        if isDay, endIsDay, end == start { end = calendar.date(byAdding: .day, value: 1, to: end) ?? end }
        guard end > start, end.timeIntervalSince(start) <= 366 * 86400 else { throw PhoneActionError.invalid }
        return end
    }

    private static func reminder(_ args: JSONValue) throws -> [Int]? {
        guard let minutes = args["reminderMinutes"]?.int else { return nil }
        guard (0...20160).contains(minutes) else { throw PhoneActionError.invalid }
        return [minutes]
    }
}
