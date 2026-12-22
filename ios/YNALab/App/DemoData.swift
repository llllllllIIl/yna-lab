#if targetEnvironment(simulator)
import Foundation
import SwiftData

/// Made-up appointments and alarms for the automatic pictures.
enum DemoData {
    @MainActor
    static func fill(_ store: ModelContainer) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Now.date)
        func add(_ day: Int, _ from: (Int, Int), _ to: (Int, Int), _ title: String, priority: Bool = false, done: Bool = false, notes: String = "") {
            let date = calendar.date(byAdding: .day, value: day, to: today)!
            store.mainContext.insert(AgendaItem(
                title: title,
                start: calendar.date(bySettingHour: from.0, minute: from.1, second: 0, of: date)!,
                end: calendar.date(bySettingHour: to.0, minute: to.1, second: 0, of: date)!,
                priority: priority, done: done, notes: notes))
        }
        add(0, (8, 30), (9, 0), "Colazione con Marta", done: true)
        add(0, (10, 30), (11, 30), "Revisione dei render della cucina", priority: true, notes: "Portare le tre versioni.")
        add(0, (13, 0), (14, 0), "Pranzo")
        add(0, (15, 0), (15, 30), "Dentista", notes: "Via Verdi 12")
        add(0, (18, 30), (20, 0), "Palestra")
        add(1, (9, 0), (10, 0), "Chiamata con il cliente", priority: true)
        add(1, (17, 0), (18, 0), "Ritirare il pacco")
        add(3, (20, 30), (23, 0), "Cinema")
        for alarm in [AlarmEntry(hour: 7, minute: 30, weekdays: [2, 3, 4, 5, 6]),
                      AlarmEntry(hour: 9, minute: 0, weekdays: [1, 7], sound: AlarmSounds.all[1].file),
                      AlarmEntry(hour: 14, minute: 45, sound: AlarmSounds.all[2].file, enabled: false)] {
            store.mainContext.insert(alarm)
        }
        try? store.mainContext.save()
    }
}
#endif
