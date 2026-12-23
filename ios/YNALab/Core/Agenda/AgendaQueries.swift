import Foundation

/// Appointments of a day, how they share the page, and the free time between them.
enum AgendaQueries {
    /// What happens in the range, repeated appointments included, earliest first.
    static func events(_ entries: [AgendaEntry], in range: DateInterval, calendar: Calendar) -> [AgendaEvent] {
        entries.flatMap { events($0, in: range, calendar: calendar) }.sorted(by: isBefore)
    }

    static func isBefore(_ a: AgendaEvent, _ b: AgendaEvent) -> Bool {
        (a.start, a.isAllDay ? 0 : 1, a.end, a.title) < (b.start, b.isAllDay ? 0 : 1, b.end, b.title)
    }

    private static func events(_ entry: AgendaEntry, in range: DateInterval, calendar: Calendar) -> [AgendaEvent] {
        let length = max(0, entry.end.timeIntervalSince(entry.start))
        guard let recurrence = entry.plan.recurrence else {
            return touches(entry.start, entry.end, range) ? [event(entry, start: entry.start, end: entry.end, done: entry.done)] : []
        }
        // One that began before the range may still be going on.
        let wide = DateInterval(start: range.start.addingTimeInterval(-length), end: range.end)
        return recurrence.starts(from: entry.start, in: wide, calendar: calendar).compactMap { start in
            guard !entry.plan.removed.contains(where: { calendar.isDate($0, inSameDayAs: start) }) else { return nil }
            let end = start.addingTimeInterval(length)
            guard touches(start, end, range) else { return nil }
            return event(entry, start: start, end: end, done: entry.plan.done.contains { calendar.isDate($0, inSameDayAs: start) })
        }
    }

    private static func event(_ entry: AgendaEntry, start: Date, end: Date, done: Bool) -> AgendaEvent {
        AgendaEvent(entry: entry.id, title: entry.title, start: start, end: end, isAllDay: entry.plan.allDay, priority: entry.priority, done: done,
                    notes: entry.notes, repeats: entry.plan.recurrence != nil)
    }

    /// Something without length belongs to the moment it starts.
    private static func touches(_ start: Date, _ end: Date, _ range: DateInterval) -> Bool {
        end > start ? start < range.end && end > range.start : start >= range.start && start < range.end
    }

    static func day(_ date: Date, calendar: Calendar) -> DateInterval {
        calendar.dateInterval(of: .day, for: date) ?? DateInterval(start: date, duration: 86400)
    }

    // MARK: Sharing the page

    /// Where an appointment goes when others happen at the same time.
    struct Place: Equatable {
        let event: AgendaEvent
        /// 0 or 1.
        var column = 0
        var columns = 1
        /// Others that found no room in the second column, under this one.
        var hidden: [AgendaEvent] = []
    }

    /// Two columns at most. `minimum`: seconds that the shortest box covers on the page, or two short ones would overlap.
    static func places(_ events: [AgendaEvent], minimum: TimeInterval) -> [Place] {
        var out: [Place] = [], group: [Place] = []
        var ends: [Date] = [.distantPast, .distantPast]
        func close() {
            let isShared = group.contains { $0.column == 1 }
            out += group.map { place in
                var place = place
                place.columns = isShared ? 2 : 1
                return place
            }
            group = []
            ends = [.distantPast, .distantPast]
        }
        for event in events where !event.isAllDay {
            if event.start >= max(ends[0], ends[1]) { close() }
            let end = max(event.end, event.start.addingTimeInterval(minimum))
            if let column = ends.firstIndex(where: { $0 <= event.start }) {
                group.append(Place(event: event, column: column))
                ends[column] = end
            } else if let last = group.lastIndex(where: { $0.column == 1 }) {
                group[last].hidden.append(event)
            }
        }
        close()
        return out
    }

    /// Free time of more than an hour between two appointments of the day.
    /// `now`: of the time that is passing only what is left counts, when it is at least half an hour.
    static func gaps(_ events: [AgendaEvent], longerThan seconds: TimeInterval = 3600, from now: Date? = nil) -> [DateInterval] {
        var out: [DateInterval] = []
        var busy: Date?
        for event in events where !event.isAllDay {
            if let busy, event.start.timeIntervalSince(busy) > seconds { out.append(DateInterval(start: busy, end: event.start)) }
            busy = max(busy ?? event.end, event.end)
        }
        guard let now else { return out }
        return out.compactMap { gap in
            guard gap.start < now, gap.end > now else { return gap }
            return gap.end.timeIntervalSince(now) >= 1800 ? DateInterval(start: now, end: gap.end) : nil
        }
    }

    /// The next quarter of an hour, or this one if it begins now.
    static func quarter(after date: Date, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        return day.addingTimeInterval((date.timeIntervalSince(day) / 900).rounded(.up) * 900)
    }

    // MARK: Now

    enum Moment: Equatable {
        case nothing
        case next(AgendaEvent)
        case current(AgendaEvent)
        case finished
    }

    /// How the day is going.
    static func moment(_ events: [AgendaEvent], now: Date) -> Moment {
        let open = events.filter { !$0.isAllDay && !$0.done }
        if let current = open.last(where: { $0.start <= now && $0.end > now }) { return .current(current) }
        if let next = open.first(where: { $0.start > now }) { return .next(next) }
        return events.isEmpty ? .nothing : .finished
    }

    /// The hour of a drag, on the quarters.
    static func snapped(_ date: Date, by seconds: TimeInterval, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        let quarters = (date.addingTimeInterval(seconds).timeIntervalSince(day) / 900).rounded()
        return day.addingTimeInterval(min(95, max(0, quarters)) * 900)
    }
}
