import SwiftData
import XCTest
@testable import YNALab

final class AlarmPlanTests: XCTestCase {
    private func next(_ hour: Int, _ minute: Int, _ weekdays: [Int], after: Date) -> Date? {
        AlarmPlan.next(hour: hour, minute: minute, weekdays: weekdays, after: after, calendar: Rome.calendar)
    }

    func testTheNextTime() {
        XCTAssertEqual(next(20, 0, [], after: Rome.at(19, 19)), Rome.at(19, 20))
        XCTAssertEqual(next(7, 30, [], after: Rome.at(19, 19)), Rome.at(20, 7, 30))
        XCTAssertEqual(next(7, 30, [], after: Rome.at(19, 7, 30)), Rome.at(20, 7, 30))
        // Saturday the 19th: the next working day is Monday.
        XCTAssertEqual(next(7, 0, [2, 3, 4, 5, 6], after: Rome.at(19, 6)), Rome.at(21, 7))
        XCTAssertEqual(next(7, 0, [7], after: Rome.at(19, 8)), Rome.at(26, 7))
    }

    private func alarm(_ weekdays: [Int] = [], due: Date?, enabled: Bool = true) -> AlarmSpec {
        AlarmSpec(hour: 7, minute: 30, weekdays: weekdays, enabled: enabled, scheduledFor: due, systemID: UUID())
    }

    private func fixes(_ alarms: [AlarmSpec], system: Set<UUID>, alerting: Set<UUID> = [], others: Set<UUID> = [], all: Bool = false,
                       strays: AlarmPlan.Strays = .cancel) -> [AlarmPlan.Fix] {
        AlarmPlan.fixes(alarms, system: system, alerting: alerting, others: others, now: Rome.at(22, 8), all: all, strays: strays)
    }

    func testTheOnesThatNobodyKnows() {
        let known = alarm(due: Rome.at(23, 7, 30)), stray = UUID()
        let system: Set<UUID> = [known.nameInSystem, stray]
        XCTAssertEqual(fixes([known], system: system), [.cancel(stray)])
        XCTAssertEqual(fixes([known], system: system, strays: .leave), [])
        XCTAssertEqual(fixes([known], system: system, strays: .adopt), [.adopt(stray)])
        XCTAssertEqual(fixes([], system: [stray], alerting: [stray], strays: .adopt), [])
    }

    func testNothingToPutRight() {
        let once = alarm(due: Rome.at(23, 7, 30)), daily = alarm([2, 3], due: Rome.at(23, 7, 30)), off = alarm(due: nil, enabled: false)
        XCTAssertEqual(fixes([once, daily, off], system: [once.nameInSystem, daily.nameInSystem]), [])
    }

    func testWhatHasRung() {
        let once = alarm(due: Rome.at(22, 7, 30)), daily = alarm([3], due: Rome.at(22, 7, 30))
        XCTAssertEqual(fixes([once, daily], system: [daily.nameInSystem]), [.switchOff(once.id), .moveOn(daily.id)])
        // While it is ringing nothing is touched.
        XCTAssertEqual(fixes([once], system: [once.nameInSystem], alerting: [once.nameInSystem]), [])
    }

    func testWhatTheSystemLost() {
        let once = alarm(due: Rome.at(23, 7, 30)), daily = alarm([3], due: Rome.at(29, 7, 30))
        XCTAssertEqual(fixes([once, daily], system: []), [.schedule(once.id), .schedule(daily.id)])
        XCTAssertEqual(fixes([once], system: [once.nameInSystem], all: true), [.schedule(once.id)])
    }

    func testAlarmsOfVersionOne() {
        // No date and no name of their own: there, it still has to ring; not there, it has rung.
        var there = AlarmSpec(hour: 7, minute: 30), gone = AlarmSpec(hour: 7, minute: 0)
        there.systemID = nil
        gone.systemID = nil
        XCTAssertEqual(fixes([there, gone], system: [there.id], all: true), [.schedule(there.id), .switchOff(gone.id)])
    }

    func testStrayOnesGoButNotTheCallsBack() {
        let stray = UUID(), back = UUID(), off = alarm(due: nil, enabled: false)
        XCTAssertEqual(fixes([], system: [stray, back], others: [back]), [.cancel(stray)])
        XCTAssertEqual(fixes([off], system: [off.nameInSystem]), [.cancel(off.nameInSystem)])
    }

    func testAnAnswerOfAnotherMorning() {
        XCTAssertTrue(AlarmPlan.isRecent(Rome.at(22, 7, 55), now: Rome.at(22, 8)))
        XCTAssertFalse(AlarmPlan.isRecent(Rome.at(22, 7, 45), now: Rome.at(22, 8)))
        XCTAssertFalse(AlarmPlan.isRecent(Rome.at(22, 8, 1), now: Rome.at(22, 8)))
        XCTAssertFalse(AlarmPlan.isRecent(nil, now: Rome.at(22, 8)))
    }

    func testTheNight() {
        XCTAssertEqual(AlarmPlan.night(until: Rome.at(23, 7, 30), now: Rome.at(22, 23, 30)), 1.0 / 3, accuracy: 0.001)
        XCTAssertEqual(AlarmPlan.night(until: Rome.at(23, 7, 30), now: Rome.at(22, 8)), 0)
        let hours = AlarmPlan.hours(before: Rome.at(23, 7, 30), calendar: Rome.calendar)
        XCTAssertEqual(hours.map(\.hour), [20, 22, 0, 2, 4, 6])
        XCTAssertEqual(hours[0].place, 0.5 / 12, accuracy: 0.001)
    }

    func testWords() {
        XCTAssertEqual(AlarmWords.days([]), "una volta")
        XCTAssertEqual(AlarmWords.days([6, 5, 4, 3, 2]), "giorni feriali")
        XCTAssertEqual(AlarmWords.days([1, 7]), "sabato e domenica")
        XCTAssertEqual(AlarmWords.days([2, 4, 5, 6]), "lun, mer, gio, ven")
        XCTAssertEqual(AlarmWords.line(AlarmSpec(hour: 7, minute: 0, weekdays: [1, 7], label: "Fine settimana")), "Fine settimana, sabato e domenica")
        XCTAssertEqual(AlarmWords.line(AlarmSpec(hour: 7, minute: 0)), "Una volta")
        func countdown(_ date: Date) -> String { AlarmWords.countdown(to: date, now: Rome.at(22, 23, 18)).map { "\($0.number) \($0.unit)" }.joined(separator: " ") }
        XCTAssertEqual(countdown(Rome.at(23, 7, 30)), "8 ore 12 min")
        XCTAssertEqual(countdown(Rome.at(25, 2, 18)), "2 giorni 3 ore")
        XCTAssertEqual(countdown(Rome.at(23, 0, 18)), "1 ora")
        XCTAssertEqual(countdown(Rome.at(22, 23, 18).addingTimeInterval(20)), "1 min")
    }
}

@MainActor
final class AlarmServiceTests: XCTestCase {
    private var container: ModelContainer!
    private var ringer: PretendRinger!
    private var router: Router!
    private var banners: Banners!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "alarms")
        defaults.removePersistentDomain(forName: "alarms")
        container = try ModelContainer(for: Schema([AgendaItem.self, AlarmEntry.self]), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        ringer = PretendRinger(isAllowed: true)
    }

    private func service(_ entries: [AlarmEntry] = []) async throws -> AlarmService {
        entries.forEach(container.mainContext.insert)
        try container.mainContext.save()
        router = Router()
        banners = Banners()
        let service = AlarmService(store: container, router: router, banners: banners, ringer: ringer, defaults: defaults)
        service.start()
        // The first one schedules everything again, under other names.
        await service.check()
        return service
    }

    /// The saved alarms cannot be read yet: the ones that iOS has must go on ringing, and be there again later.
    func testAlarmsOutliveAStoreThatDoesNotOpen() async throws {
        let clock = AlarmRing.When.clock(hour: 7, minute: 30, weekdays: [2, 3]), id = UUID()
        try await ringer.schedule(AlarmRing(id: id, alarm: nil, when: clock, title: "Sveglia", sound: "suoneria-soft.caf", isCall: false, snoozeMinutes: 9))
        let service = AlarmService(store: container, router: Router(), banners: Banners(), ringer: ringer, defaults: defaults, isWaiting: true)
        service.start()
        await service.check()
        XCTAssertEqual(Array(ringer.rings.keys), [id])
        XCTAssertTrue(service.alarms.isEmpty)

        service.haveBeenLost()
        service.use(container)
        await service.check()
        XCTAssertEqual(Array(ringer.rings.keys), [id])
        XCTAssertEqual(service.alarms.map(\.nameInSystem), [id])
        XCTAssertEqual(service.alarms.map(\.weekdays), [[2, 3]])
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<AlarmEntry>()), 1)
        try await service.delete(service.alarms[0].id)
        XCTAssertTrue(ringer.rings.isEmpty)
    }

    private func eventually(_ what: String, _ check: () -> Bool) async {
        for _ in 0..<500 where !check() { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(check(), what)
    }

    func testSavingChangingAndDeleting() async throws {
        let service = try await service()
        var alarm = try await service.put(AlarmSpec(hour: 7, minute: 30, weekdays: [2, 3], label: "Lavoro"))
        XCTAssertEqual(ringer.rings.values.map(\.when), [.clock(hour: 7, minute: 30, weekdays: [2, 3])])
        XCTAssertNotNil(alarm.scheduledFor)
        alarm.hour = 8
        alarm = try await service.put(alarm)
        XCTAssertEqual(ringer.rings.values.map(\.when), [.clock(hour: 8, minute: 30, weekdays: [2, 3])])
        XCTAssertEqual(service.alarms, [alarm])
        try await service.setEnabled(alarm.id, false)
        XCTAssertTrue(ringer.rings.isEmpty)
        XCTAssertEqual(service.alarms.map(\.enabled), [false])
        try await service.delete(alarm.id)
        XCTAssertTrue(service.alarms.isEmpty)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<AlarmEntry>()), 0)
    }

    func testARefusalNeverCostsAWorkingAlarm() async throws {
        let service = try await service()
        var alarm = try await service.put(AlarmSpec(hour: 7, minute: 30))
        ringer.accepts = false
        alarm.hour = 9
        do {
            try await service.put(alarm)
            XCTFail("the system said no")
        } catch { XCTAssertEqual(error as? AlarmProblem, .tooMany) }
        XCTAssertEqual(ringer.rings.values.map(\.when), [.clock(hour: 7, minute: 30, weekdays: [])])
        XCTAssertEqual(service.alarms.map(\.hour), [7])
    }

    func testWithoutPermissionItWaits() async throws {
        ringer.isAllowed = false
        let service = try await service()
        try await service.put(AlarmSpec(hour: 7, minute: 30))
        XCTAssertTrue(service.isRefused)
        XCTAssertNil(service.next(after: Date()))
        XCTAssertTrue(ringer.rings.isEmpty)
        ringer.isAllowed = true
        await service.check()
        XCTAssertFalse(service.isRefused)
        XCTAssertEqual(ringer.rings.count, 1)
        XCTAssertNotNil(service.next(after: Date()))
    }

    func testAChangeWithoutPermissionWaitsToo() async throws {
        let service = try await service()
        var alarm = try await service.put(AlarmSpec(hour: 7, minute: 30))
        ringer.isAllowed = false
        alarm.hour = 9
        try await service.put(alarm)
        ringer.isAllowed = true
        await service.check()
        XCTAssertEqual(ringer.rings.values.map(\.when), [.clock(hour: 9, minute: 30, weekdays: [])])
    }

    func testAnAlarmOfVersionOneIsScheduledAgain() async throws {
        let old = AlarmEntry(hour: 7, minute: 30, weekdays: [2])
        try await ringer.schedule(AlarmRing(id: old.id, alarm: old.id, when: .clock(hour: 7, minute: 30, weekdays: [2]), title: "", sound: "", isCall: true, snoozeMinutes: 9))
        let service = try await service([old])
        await service.check()
        XCTAssertEqual(ringer.rings.count, 1)
        XCTAssertNil(ringer.rings[old.id])
        XCTAssertEqual(service.alarms.first?.systemID, ringer.rings.keys.first)
        // The second time there is nothing to do.
        let before = ringer.rings
        await service.check()
        XCTAssertEqual(ringer.rings, before)
    }

    func testManyTouchesInARow() async throws {
        let service = try await service()
        let alarm = try await service.put(AlarmSpec(hour: 7, minute: 30))
        async let first: Void = service.setEnabled(alarm.id, false)
        async let second: Void = service.setEnabled(alarm.id, true)
        async let third: Void = service.check()
        _ = try await (first, second, third)
        XCTAssertEqual(ringer.rings.count, service.alarms[0].enabled ? 1 : 0)
        XCTAssertEqual(service.alarms[0].enabled ? service.alarms[0].systemID : nil, ringer.rings.keys.first)
    }

    func testRingingOpensThePageAndTheAnswerTheCall() async throws {
        let service = try await service()
        let alarm = try await service.put(AlarmSpec(hour: 7, minute: 30, label: "Lavoro"))
        var calls: [CallKind] = []
        router.startCall = { calls.append($0) }
        service.becameActive()
        ringer.ring(alarm.nameInSystem)
        await eventually("the page is open") { router.cover == .ringing }
        XCTAssertEqual(service.ringing?.alarm, alarm.id)
        service.answer()
        XCTAssertEqual(calls, [.briefing])
        XCTAssertNil(router.cover)
        XCTAssertTrue(ringer.rings.isEmpty)
    }

    func testStoppedFromTheLockScreen() async throws {
        let service = try await service()
        let alarm = try await service.put(AlarmSpec(hour: 7, minute: 30))
        service.becameActive()
        ringer.ring(alarm.nameInSystem)
        await eventually("the page is open") { router.cover == .ringing }
        ringer.stop(alarm.nameInSystem)
        await service.check()
        XCTAssertNil(router.cover)
        XCTAssertNil(service.ringing)
    }

    func testCallsBackLater() async throws {
        let service = try await service()
        // Not in the next minutes, whatever the time of this test.
        var alarm = AlarmSpec(hour: (Calendar.current.component(.hour, from: Date()) + 12) % 24, minute: 30)
        alarm.snoozeMinutes = 5
        alarm = try await service.put(alarm)
        ringer.ring(alarm.nameInSystem)
        let isDone = await service.snooze(alarm.nameInSystem)
        XCTAssertTrue(isDone)
        XCTAssertEqual(ringer.rings.count, 1)
        guard case .date(let date)? = ringer.rings.values.first?.when else { return XCTFail("a date") }
        XCTAssertEqual(date.timeIntervalSinceNow, 300, accuracy: 5)
        XCTAssertEqual(service.next(after: Date()).map { abs($0.timeIntervalSince(date)) < 1 }, true)
        // The clean-up knows it, and that the alarm has rung.
        await service.check()
        XCTAssertEqual(ringer.rings.count, 1)
        XCTAssertEqual(service.alarms.map(\.enabled), [false])
    }

    func testAnsweredOnTheLockScreen() async throws {
        let service = try await service()
        var calls: [CallKind] = []
        router.startCall = { calls.append($0) }
        AnsweredAlarm.write(Date().addingTimeInterval(-3600), in: defaults)
        service.becameActive()
        XCTAssertEqual(calls, [])
        AnsweredAlarm.write(Date(), in: defaults)
        service.answered()
        service.answered()
        XCTAssertEqual(calls, [.briefing])
    }

    func testThePlainAlarm() async throws {
        let service = try await service()
        try await service.put(AlarmSpec(hour: 7, minute: 30, label: "Lavoro"))
        XCTAssertEqual(ringer.rings.values.map(\.title), ["Claude ti chiama"])
        service.setCall(false)
        await eventually("scheduled again") { ringer.rings.values.map(\.title) == ["Lavoro"] }
        XCTAssertEqual(ringer.rings.values.map(\.isCall), [false])
        XCTAssertEqual(defaults.object(forKey: "morningWithClaude") as? Bool, false)
    }

    func testClaude() async throws {
        let service = try await service()
        let id = try await service.perform("alarm_add", ["hour": 6, "minute": 45, "weekdays": [2, 2, 4], "label": "Treno"])["id"]
        XCTAssertEqual(service.alarms.map(\.weekdays), [[2, 4]])
        let list = try await service.perform("alarms_list", [:])["alarms"]?.array
        XCTAssertEqual(list, [["id": id ?? .null, "hour": 6, "minute": 45, "weekdays": [2, 4], "label": "Treno", "enabled": true]])
        _ = try await service.perform("alarm_set_enabled", ["id": id ?? .null, "enabled": false])
        XCTAssertEqual(service.alarms.map(\.enabled), [false])
        _ = try await service.perform("alarm_delete", ["id": id ?? .null])
        XCTAssertTrue(service.alarms.isEmpty)
        banners.current?.action()
        await eventually("it is back") { service.alarms.count == 1 }
        await refuses("alarm_add", ["hour": 24, "minute": 0], .invalid, service)
        await refuses("alarm_add", ["hour": 7, "minute": 0, "weekdays": [0]], .invalid, service)
        await refuses("alarm_delete", ["id": .string(UUID().uuidString)], .notFound, service)
        ringer.isAllowed = false
        await refuses("alarm_add", ["hour": 7, "minute": 0], .notAuthorized, service)
        XCTAssertEqual(service.alarms.count, 1)
    }

    private func refuses(_ op: String, _ args: JSONValue, _ expected: PhoneActionError, _ service: AlarmService) async {
        do {
            _ = try await service.perform(op, args)
            XCTFail("\(op) \(args)")
        } catch { XCTAssertEqual(error as? PhoneActionError, expected) }
    }
}
