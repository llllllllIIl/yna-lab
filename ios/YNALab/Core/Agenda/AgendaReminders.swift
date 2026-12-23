import Foundation

/// Which notifications the iPhone must keep ready for the appointments.
enum AgendaReminders {
    struct Notice: Equatable, Sendable {
        let id: String
        let date: Date
        let title: String
        let text: String
        /// The day to open.
        let start: Date
        let entry: UUID
    }

    /// iOS keeps 64 for the whole app: the nearest ones, the others when these have rung.
    static func plan(_ entries: [AgendaEntry], now: Date, calendar: Calendar, days: Int = 60, limit: Int = 48) -> [Notice] {
        let range = DateInterval(start: calendar.startOfDay(for: now), duration: Double(days) * 86400)
        let notices = entries.filter { !$0.plan.reminders.isEmpty }.flatMap { entry in
            AgendaQueries.events([entry], in: range, calendar: calendar).filter { !$0.done }.flatMap { event in
                Set(entry.plan.reminders).compactMap { minutes -> Notice? in
                    let date = moment(event, minutes, calendar)
                    guard date > now else { return nil }
                    return Notice(id: "\(entry.id.uuidString) \(Int(event.start.timeIntervalSince1970)) \(minutes)", date: date, title: event.title,
                                  text: text(event, at: date, calendar), start: event.start, entry: entry.id)
                }
            }
        }
        return Array(notices.sorted { ($0.date, $0.id) < ($1.date, $1.id) }.prefix(limit))
    }

    /// A whole day is told at nine in the morning.
    private static func moment(_ event: AgendaEvent, _ minutes: Int, _ calendar: Calendar) -> Date {
        guard event.isAllDay else { return event.start.addingTimeInterval(Double(-minutes) * 60) }
        let day = calendar.date(byAdding: .day, value: -(minutes / 1440), to: event.start) ?? event.start
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
    }

    private static func text(_ event: AgendaEvent, at date: Date, _ calendar: Calendar) -> String {
        let when = AgendaWords.when(event.start, allDay: event.isAllDay, now: date, calendar: calendar).firstUppercased
        return event.notes.isEmpty ? when : "\(when). \(event.notes.prefix(120))"
    }
}
