#if targetEnvironment(simulator)
import Foundation
import SwiftData

/// Made-up appointments and alarms for the automatic pictures.
enum DemoData {
    @MainActor
    static func fill(_ store: ModelContainer) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Now.date)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
        func add(_ offset: Int, _ from: (Int, Int), _ to: (Int, Int), _ title: String, priority: Bool = false, done: Bool = false, notes: String = "", plan: AgendaPlan = AgendaPlan()) {
            let item = AgendaItem(
                title: title,
                start: calendar.date(bySettingHour: from.0, minute: from.1, second: 0, of: day(offset)) ?? day(offset),
                end: calendar.date(bySettingHour: to.0, minute: to.1, second: 0, of: day(offset)) ?? day(offset),
                priority: priority, done: done, notes: notes)
            item.uid = UUID()
            item.planData = plan.data
            store.mainContext.insert(item)
        }
        func wholeDay(_ offset: Int, _ title: String) {
            let item = AgendaItem(title: title, start: day(offset), end: day(offset + 1))
            item.uid = UUID()
            item.planData = AgendaPlan(allDay: true).data
            store.mainContext.insert(item)
        }
        add(0, (8, 30), (9, 0), "Colazione con Marta", done: true)
        add(0, (10, 30), (11, 30), "Revisione dei render della cucina", priority: true, notes: "Portare le tre versioni.", plan: AgendaPlan(reminders: [10]))
        add(0, (13, 0), (14, 0), "Pranzo")
        add(0, (15, 0), (15, 30), "Dentista", notes: "Via Verdi 12")
        add(-7, (18, 30), (20, 0), "Palestra", plan: AgendaPlan(recurrence: Recurrence(.week, weekdays: [calendar.component(.weekday, from: today)])))
        wholeDay(1, "Compleanno di Sara")
        add(1, (9, 0), (10, 0), "Chiamata con il cliente", priority: true)
        add(1, (9, 30), (10, 30), "Consegna del divano")
        add(1, (17, 0), (18, 0), "Ritirare il pacco")
        add(3, (20, 30), (23, 0), "Cinema")

        let weekday = AlarmEntry(hour: 7, minute: 30, weekdays: [2, 3, 4, 5, 6]), weekend = AlarmEntry(hour: 9, minute: 15, weekdays: [1, 7], sound: AlarmSounds.all[1].file)
        let gym = AlarmEntry(hour: 18, minute: 0, sound: AlarmSounds.all[2].file, enabled: LaunchOptions.step == "tonight")
        weekday.label = "Lavoro"
        weekend.label = "Fine settimana"
        gym.label = "Palestra"
        gym.scheduledFor = .distantFuture
        if LaunchOptions.step != "none" { for alarm in [weekday, weekend, gym] { store.mainContext.insert(alarm) } }
        try? store.mainContext.save()
    }
}

/// Alarms that never ring: AlarmKit does not work in the simulator.
@MainActor
final class PretendRinger: AlarmRinger {
    var isAllowed: Bool?
    var accepts = true
    private(set) var rings: [UUID: AlarmRing] = [:]
    private(set) var alerting: Set<UUID> = []
    private var stream: AsyncStream<Void>.Continuation?

    init(isAllowed: Bool? = LaunchOptions.step == "refused" ? false : true) { self.isAllowed = isAllowed }

    func askPermission() async -> Bool {
        isAllowed = isAllowed ?? true
        return isAllowed ?? false
    }

    func alarms() throws -> [UUID: Bool] { Dictionary(uniqueKeysWithValues: rings.keys.map { ($0, alerting.contains($0)) }) }

    func time(of id: UUID) -> AlarmRing.When? { rings[id]?.when }

    func schedule(_ ring: AlarmRing) async throws {
        guard accepts else { throw AlarmProblem.tooMany }
        rings[ring.id] = ring
    }

    func cancel(_ id: UUID) { remove(id) }
    func stop(_ id: UUID) { alerting.contains(id) ? remove(id) : () }

    /// The time has come.
    func ring(_ id: UUID) {
        alerting.insert(id)
        stream?.yield()
    }

    func changes() -> AsyncStream<Void> {
        AsyncStream { stream in
            self.stream = stream
            stream.yield()
        }
    }

    private func remove(_ id: UUID) {
        rings[id] = nil
        alerting.remove(id)
    }
}
#endif
