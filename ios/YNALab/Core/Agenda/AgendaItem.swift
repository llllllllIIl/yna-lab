import Foundation
import SwiftData

/// An appointment as it is stored. The first six fields are the ones of version 1; what came later is optional,
/// so that an old store opens as it is.
@Model
final class AgendaItem {
    var title: String
    var start: Date
    var end: Date
    var priority: Bool
    var done: Bool
    var notes: String
    /// Given the first time the app reads the item.
    var uid: UUID?
    /// `AgendaPlan` as JSON.
    var planData: Data?

    init(title: String, start: Date, end: Date, priority: Bool = false, done: Bool = false, notes: String = "", plan: AgendaPlan = AgendaPlan()) {
        self.title = title
        self.start = start
        self.end = end
        self.priority = priority
        self.done = done
        self.notes = notes
        uid = UUID()
        planData = plan.data
    }
}

/// What version 2 knows more about an appointment.
struct AgendaPlan: Codable, Equatable, Sendable {
    var allDay = false
    /// Minutes before the start.
    var reminders: [Int] = []
    var recurrence: Recurrence?
    /// Days of a repeated appointment that were removed.
    var removed: [Date] = []
    /// Days of a repeated appointment already done.
    var done: [Date] = []

    init(allDay: Bool = false, reminders: [Int] = [], recurrence: Recurrence? = nil) {
        self.allDay = allDay
        self.reminders = reminders
        self.recurrence = recurrence
    }

    init(_ data: Data?) {
        self = data.flatMap { try? JSONDecoder().decode(AgendaPlan.self, from: $0) } ?? AgendaPlan()
    }

    /// nil when there is nothing to remember.
    var data: Data? { self == AgendaPlan() ? nil : try? JSONEncoder().encode(self) }
}

/// A plain copy of an appointment, for the logic and the pages.
struct AgendaEntry: Equatable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var start: Date
    var end: Date
    var priority = false
    var done = false
    var notes = ""
    var plan = AgendaPlan()
}

/// One appointment on one day: a repeated one gives many.
struct AgendaEvent: Equatable, Identifiable, Sendable {
    /// Of the appointment it comes from; nil for the ones of the iPhone's calendar.
    let entry: UUID?
    var title: String
    var start: Date
    var end: Date
    var isAllDay = false
    var priority = false
    var done = false
    var notes = ""
    var repeats = false
    /// The calendar of the iPhone it was read from.
    var calendar: String?

    var id: String { "\(entry?.uuidString ?? "\(calendar ?? "") \(title)") \(start.timeIntervalSinceReferenceDate)" }
    var isOurs: Bool { entry != nil }
}

/// "Every Tuesday and Thursday until June".
struct Recurrence: Codable, Equatable, Hashable, Sendable {
    enum Unit: String, Codable, Sendable { case day, week, month, year }

    var unit: Unit
    var every = 1
    /// Numbers of `Calendar`, 1 = Sunday; only for weeks. Empty: the day of the start.
    var weekdays: [Int] = []
    /// The last day, included.
    var until: Date?

    init(_ unit: Unit, every: Int = 1, weekdays: [Int] = [], until: Date? = nil) {
        self.unit = unit
        self.every = every
        self.weekdays = weekdays
        self.until = until
    }

    /// The starts in the range, its end excluded. Always counted from the first one: the 31st does not slide to the 28th
    /// after February, and the hour stays the same when the clocks change.
    func starts(from start: Date, in range: DateInterval, calendar: Calendar) -> [Date] {
        var calendar = calendar
        calendar.firstWeekday = 2
        let last = until.map { calendar.dateInterval(of: .day, for: $0)?.end ?? $0 } ?? .distantFuture
        let end = min(range.end, last)
        guard start < end else { return [] }
        let step = max(1, every)
        var out: [Date] = []
        // Far from the beginning, skip what comes before the range.
        let unit: Calendar.Component = switch unit { case .day: .day; case .week: .weekOfYear; case .month: .month; case .year: .year }
        let away = calendar.dateComponents([unit], from: start, to: max(start, range.start)).value(for: unit) ?? 0
        var turn = max(0, away / step - 1)
        let monday = calendar.dateInterval(of: .weekOfYear, for: start)?.start ?? start
        let time = calendar.dateComponents([.hour, .minute, .second], from: start)
        while out.count < 400 {
            var dates: [Date] = []
            if self.unit == .week {
                guard let week = calendar.date(byAdding: .weekOfYear, value: turn * step, to: monday) else { break }
                let days = weekdays.isEmpty ? [calendar.component(.weekday, from: start)] : weekdays
                dates = days.map { ($0 + 5) % 7 }.sorted().compactMap { offset in
                    calendar.date(byAdding: .day, value: offset, to: week).flatMap {
                        calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: $0)
                    }
                }
                if week >= end { break }
            } else {
                guard let date = calendar.date(byAdding: unit, value: turn * step, to: start) else { break }
                if date >= end { break }
                dates = [date]
            }
            out += dates.filter { $0 >= start && $0 >= range.start && $0 < end }
            turn += 1
        }
        return out
    }
}
