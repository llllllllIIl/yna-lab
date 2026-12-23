import Foundation
import SwiftData

/// An alarm as it is kept on the phone. Fields are only ever added, with a default: old alarms must open.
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
    var label: String?
    /// When it rings next; in the past: it has rung.
    var scheduledFor: Date?
    var snoozeMinutes: Int = 9
    /// Its name in the system, a new one at every change; nil: `id`, as in version 1.
    var systemID: UUID?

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

/// A plain copy of an alarm, for the pages and for the calculations.
struct AlarmSpec: Identifiable, Equatable, Sendable {
    var id = UUID()
    var hour: Int
    var minute: Int
    var weekdays: [Int] = []
    var label = ""
    var sound = AlarmSounds.all[0].file
    var enabled = true
    var snoozeMinutes = 9
    var scheduledFor: Date?
    var systemID: UUID?

    var nameInSystem: UUID { systemID ?? id }
}

extension AlarmSpec {
    init(_ entry: AlarmEntry) {
        self.init(id: entry.id, hour: entry.hour, minute: entry.minute, weekdays: entry.weekdays, label: entry.label ?? "", sound: entry.sound,
                  enabled: entry.enabled, snoozeMinutes: entry.snoozeMinutes, scheduledFor: entry.scheduledFor, systemID: entry.systemID)
    }

    func write(to entry: AlarmEntry) {
        entry.hour = hour
        entry.minute = minute
        entry.weekdays = weekdays
        entry.label = label.isEmpty ? nil : label
        entry.sound = sound
        entry.enabled = enabled
        entry.snoozeMinutes = snoozeMinutes
        entry.scheduledFor = scheduledFor
        entry.systemID = systemID
    }
}

enum AlarmSounds {
    struct Sound: Identifiable, Hashable { let name: String; let file: String; var id: String { file } }
    static let all: [Sound] = [
        Sound(name: "Classica", file: "suoneria-classica.caf"),
        Sound(name: "Soft", file: "suoneria-soft.caf"),
        Sound(name: "Neon", file: "suoneria-neon.caf"),
    ]

    static func name(_ file: String) -> String { all.first { $0.file == file }?.name ?? all[0].name }
}
