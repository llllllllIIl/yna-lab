import Foundation
import SwiftData

@Model
final class AlarmEntry {
    @Attribute(.unique) var id: UUID
    var hour: Int
    var minute: Int
    /// Calendar weekday numbers 1 (Sunday) … 7 (Saturday); empty = once.
    var weekdays: [Int]
    var caller: String
    var sound: String
    var enabled: Bool

    init(id: UUID = UUID(), hour: Int, minute: Int, weekdays: [Int] = [], caller: String = "Claude",
         sound: String = AlarmSounds.all[0].file, enabled: Bool = true) {
        self.id = id
        self.hour = hour
        self.minute = minute
        self.weekdays = weekdays
        self.caller = caller
        self.sound = sound
        self.enabled = enabled
    }
}

enum AlarmSounds {
    struct Sound: Identifiable, Hashable { let name: String; let file: String; var id: String { file } }
    static let all: [Sound] = [
        Sound(name: "Classica", file: "suoneria-classica.caf"),
        Sound(name: "Soft", file: "suoneria-soft.caf"),
        Sound(name: "Neon", file: "suoneria-neon.caf"),
    ]
}

enum AlarmMath {
    /// Next time the alarm rings strictly after `now`.
    static func nextOccurrence(hour: Int, minute: Int, weekdays: [Int], after now: Date, calendar: Calendar = .current) -> Date? {
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                  let candidate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) else { continue }
            if candidate <= now { continue }
            if weekdays.isEmpty || weekdays.contains(calendar.component(.weekday, from: candidate)) { return candidate }
        }
        return nil
    }

    static let shortNames = [1: "Dom", 2: "Lun", 3: "Mar", 4: "Mer", 5: "Gio", 6: "Ven", 7: "Sab"]

    static func describe(weekdays: [Int]) -> String {
        if weekdays.isEmpty { return "Una volta" }
        if Set(weekdays) == Set(1...7) { return "Ogni giorno" }
        if Set(weekdays) == Set(2...6) { return "Giorni feriali" }
        if Set(weekdays) == [1, 7] { return "Weekend" }
        return [2, 3, 4, 5, 6, 7, 1].filter(weekdays.contains).compactMap { shortNames[$0] }.joined(separator: " ")
    }
}
