import Foundation
import Observation
import SwiftData

/// The alarms: they ring like a call from Claude, also with the app closed.
/// An alarm is shown as on only if the system has it.
@MainActor
@Observable
final class AlarmService {
    /// Something ringing now, or a call back that was asked for.
    struct Ringing: Equatable {
        let id: UUID
        var alarm: UUID?
        var snoozeMinutes = 9
    }

    /// Calls back later, or a test. Kept so that the clean-up does not take it for a stray one.
    struct Extra: Codable, Equatable {
        var alarm: UUID?
        var date: Date
    }

    /// By time of the day.
    private(set) var alarms: [AlarmSpec] = []
    /// The permission is off in the iPhone's settings: nothing rings.
    private(set) var isRefused = false
    private(set) var ringing: Ringing?
    private(set) var extras: [UUID: Extra] = [:]
    /// Claude calls and tells the day; otherwise a plain alarm.
    private(set) var isCall: Bool
    private(set) var sound: String

    @ObservationIgnored private var context: ModelContext
    /// Everything saved is here: only then an alarm that nobody knows is really nobody's.
    @ObservationIgnored private var isWhole: Bool
    @ObservationIgnored private let router: Router
    @ObservationIgnored private let banners: Banners
    @ObservationIgnored private let ringer: AlarmRinger
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var items: [UUID: AlarmEntry] = [:]
    @ObservationIgnored private var tail: Task<Void, Never>?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var isActive = false

    private enum Key {
        static let call = "morningWithClaude", sound = "alarmSound", snooze = "alarmSnoozeMinutes", extras = "alarmSnoozes", version = "alarmsScheduledBy", lost = "alarmsLost"
    }

    init(store: ModelContainer, router: Router, banners: Banners, ringer: AlarmRinger, defaults: UserDefaults = .standard, isWaiting: Bool = false) {
        context = store.mainContext
        isWhole = !isWaiting
        self.router = router
        self.banners = banners
        self.ringer = ringer
        self.defaults = defaults
        isCall = defaults.object(forKey: Key.call) as? Bool ?? true
        sound = defaults.string(forKey: Key.sound) ?? AlarmSounds.all[0].file
        extras = defaults.data(forKey: Key.extras).flatMap { try? JSONDecoder().decode([UUID: Extra].self, from: $0) } ?? [:]
    }

    /// The saved ones could be opened only now.
    func use(_ store: ModelContainer) {
        context = store.mainContext
        isWhole = true
        load()
    }

    /// The saved ones are gone, but iOS still has them: at the next check they come back from there.
    func haveBeenLost() { defaults.set(true, forKey: Key.lost) }

    func start() {
        load()
        watcher = Task { [weak self, ringer] in
            for await _ in ringer.changes() { await self?.check() }
        }
    }

    func becameActive() {
        isActive = true
        answered()
        Task { await check(isOpening: true) }
    }

    func wentToBackground() { isActive = false }

    private func load() {
        do {
            let all = try context.fetch(FetchDescriptor<AlarmEntry>())
            items = Dictionary(all.map { ($0.id, $0) }) { first, _ in first }
        } catch {
            isWhole = false
            PhoneLog.error(.life, "alarms not readable", ["error": String(describing: error).prefix(200).description])
        }
        refresh()
    }

    private func refresh() {
        alarms = items.values.map(AlarmSpec.init).sorted { ($0.hour, $0.minute, $0.id.uuidString) < ($1.hour, $1.minute, $1.id.uuidString) }
    }

    // MARK: Reading

    /// The next thing that rings, calls back included.
    func next(after now: Date) -> Date? {
        guard !isRefused else { return nil }
        let dates = alarms.filter(\.enabled).compactMap { AlarmPlan.next($0, after: now) } + extras.values.map(\.date).filter { $0 > now }
        return dates.min()
    }

    func alarm(_ id: UUID?) -> AlarmSpec? { id.flatMap { id in alarms.first { $0.id == id } } }

    // MARK: Changing

    /// One change at a time, in the order of the touches.
    private func inOrder<T: Sendable>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let before = tail
        let task = Task { @MainActor in
            await before?.value
            return try await work()
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }

    /// Adds it, or changes the one with the same id. Throws an `AlarmProblem` and changes nothing if the system says no.
    /// Without the permission it is kept, and rings as soon as the permission is there.
    @discardableResult
    func put(_ alarm: AlarmSpec) async throws -> AlarmSpec {
        try await inOrder { [self] in
            let done = try await arrange(alarm, asks: true)
            try keep(done)
            return done
        }
    }

    func setEnabled(_ id: UUID, _ on: Bool) async throws {
        guard var alarm = alarm(id) else { throw PhoneActionError.notFound }
        alarm.enabled = on
        try await put(alarm)
    }

    func delete(_ id: UUID) async throws {
        try await inOrder { [self] in
            guard let item = items[id] else { return }
            ringer.cancel(AlarmSpec(item).nameInSystem)
            for (extra, _) in extras.filter({ $0.value.alarm == id }) { drop(extra) }
            context.delete(item)
            items[id] = nil
            refresh()
            try save()
        }
    }

    /// The new one is in the system before the old one goes: a refusal never costs a working alarm.
    private func arrange(_ alarm: AlarmSpec, asks: Bool) async throws -> AlarmSpec {
        var alarm = alarm
        let old = items[alarm.id].map { AlarmSpec($0).nameInSystem }
        alarm.systemID = old
        guard alarm.enabled else {
            if let old { ringer.cancel(old) }
            alarm.scheduledFor = nil
            return alarm
        }
        guard await isAllowed(asks: asks) else {
            // A name that the system does not know: with the permission the check schedules this one and cancels the old one.
            alarm.systemID = UUID()
            alarm.scheduledFor = AlarmPlan.next(alarm, after: Date())
            return alarm
        }
        let new = UUID()
        try await ringer.schedule(ring(new, for: alarm, when: .clock(hour: alarm.hour, minute: alarm.minute, weekdays: alarm.weekdays)))
        if let old { ringer.cancel(old) }
        alarm.systemID = new
        alarm.scheduledFor = AlarmPlan.next(alarm, after: Date())
        return alarm
    }

    private func isAllowed(asks: Bool) async -> Bool {
        var allowed = ringer.isAllowed
        if allowed == nil, asks { allowed = await ringer.askPermission() }
        isRefused = allowed == false
        return allowed ?? false
    }

    private func ring(_ id: UUID, for alarm: AlarmSpec?, when: AlarmRing.When) -> AlarmRing {
        let label = alarm?.label ?? ""
        return AlarmRing(id: id, alarm: alarm?.id, when: when, title: isCall ? "Claude ti chiama" : label.isEmpty ? "Sveglia" : label,
                         sound: alarm?.sound ?? sound, isCall: isCall, snoozeMinutes: alarm?.snoozeMinutes ?? snoozeMinutes)
    }

    private func keep(_ alarm: AlarmSpec) throws {
        let item = items[alarm.id] ?? AlarmEntry(id: alarm.id, hour: alarm.hour, minute: alarm.minute)
        alarm.write(to: item)
        if items[alarm.id] == nil {
            context.insert(item)
            items[alarm.id] = item
        }
        refresh()
        try save()
    }

    private func save() throws {
        do { try context.save() } catch {
            PhoneLog.error(.life, "alarms not saved", ["error": String(describing: error).prefix(200).description])
            throw AlarmProblem.failed
        }
    }

    // MARK: Choices for all

    var snoozeMinutes: Int { defaults.object(forKey: Key.snooze) as? Int ?? 9 }

    func setSnooze(_ minutes: Int) {
        defaults.set(minutes, forKey: Key.snooze)
        rearrange { $0.snoozeMinutes = minutes }
    }

    func setCall(_ on: Bool) {
        isCall = on
        defaults.set(on, forKey: Key.call)
        rearrange { _ in }
    }

    /// Also for the alarms that had the old one.
    func setSound(_ file: String) {
        let old = sound
        sound = file
        defaults.set(file, forKey: Key.sound)
        rearrange { if $0.sound == old { $0.sound = file } }
    }

    private func rearrange(_ change: @escaping (inout AlarmSpec) -> Void) {
        Task {
            var failed = false
            for id in alarms.map(\.id) {
                try? await inOrder { [self] in
                    guard var alarm = alarm(id) else { return }
                    change(&alarm)
                    do { try keep(await arrange(alarm, asks: false)) } catch { failed = true }
                }
            }
            if failed { banners.problem("Non tutte le sveglie sono aggiornate", "Riapri l'app per riprovare.") }
        }
    }

    // MARK: Checking

    /// Compares the alarms with what the system will really ring, and puts right what differs.
    func check(isOpening: Bool = false) async {
        try? await inOrder { [self] in try await reconcile(isOpening: isOpening) }
    }

    private func reconcile(isOpening: Bool) async throws {
        let now = Date()
        isRefused = ringer.isAllowed == false && alarms.contains(where: \.enabled)
        guard ringer.isAllowed == true else { return }
        let system: [UUID: Bool]
        do { system = try ringer.alarms() } catch { return }
        let alerting = Set(system.filter(\.value).keys)
        show(alerting)

        // One that rang a moment ago and was not answered here: maybe "Rispondi" did not open the call.
        if isOpening, isCall, alerting.isEmpty, let rang = AlarmPlan.justRang(alarms, now: now) { offer(rang) }

        for (id, extra) in extras where !alerting.contains(id) && extra.date <= now && system[id] == nil { drop(id) }
        let version = Self.version
        let fixes = AlarmPlan.fixes(alarms, system: Set(system.keys), alerting: alerting, others: Set(extras.keys), now: now, all: defaults.string(forKey: Key.version) != version,
                                     strays: !isWhole ? .leave : defaults.bool(forKey: Key.lost) ? .adopt : .cancel)
        var repaired = 0, isComplete = true
        for fix in fixes {
            switch fix {
            case .switchOff(let id):
                guard var alarm = alarm(id) else { continue }
                alarm.enabled = false
                alarm.scheduledFor = nil
                try keep(alarm)
            case .moveOn(let id):
                guard var alarm = alarm(id) else { continue }
                alarm.scheduledFor = AlarmPlan.next(alarm, after: now)
                try keep(alarm)
            case .schedule(let id):
                guard let alarm = alarm(id) else { continue }
                do {
                    try keep(await arrange(alarm, asks: false))
                    if system[alarm.nameInSystem] == nil { repaired += 1 }
                } catch { isComplete = false }
            case .cancel(let id): ringer.cancel(id)
            case .adopt(let id):
                guard case .clock(let hour, let minute, let weekdays) = ringer.time(of: id) else { continue }
                var alarm = AlarmSpec(hour: hour, minute: minute, weekdays: weekdays, sound: sound, snoozeMinutes: snoozeMinutes, systemID: id)
                alarm.scheduledFor = AlarmPlan.next(alarm, after: now)
                try keep(alarm)
            }
        }
        if isWhole { defaults.removeObject(forKey: Key.lost) }
        if isComplete { defaults.set(version, forKey: Key.version) } else {
            banners.problem("Una sveglia non è pronta", "L'iPhone non l'ha accettata. Aprila e salvala di nuovo.")
        }
        if repaired > 0 { PhoneLog.info(.life, "alarms scheduled again", ["count": String(repaired)]) }
    }

    /// After an update of iOS or of the app everything is scheduled again.
    private static var version: String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "", app = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return "\(ProcessInfo.processInfo.operatingSystemVersionString) / \(app) (\(build))"
    }

    // MARK: Ringing

    private func show(_ alerting: Set<UUID>) {
        guard let id = alerting.first else {
            // Stopped from the system's own keys.
            if ringing != nil {
                ringing = nil
                if router.cover == .ringing { router.cover = nil }
            }
            return
        }
        guard ringing?.id != id else { return }
        hasRung(id)
        let alarm = alarms.first { $0.nameInSystem == id } ?? alarm(extras[id]?.alarm)
        ringing = Ringing(id: id, alarm: alarm?.id, snoozeMinutes: alarm?.snoozeMinutes ?? snoozeMinutes)
        if isActive { router.open(.ringing) }
    }

    /// After a journey it can ring before the date that was written down: without this, one that rings once would ring again.
    private func hasRung(_ id: UUID) {
        let now = Date()
        guard var alarm = alarms.first(where: { $0.nameInSystem == id }), alarm.scheduledFor ?? .distantFuture > now else { return }
        alarm.scheduledFor = now
        try? keep(alarm)
    }

    private func offer(_ alarm: AlarmSpec) {
        banners.show(Banners.Banner(title: "Buongiorno", detail: "Vuoi che Claude ti racconti la giornata?", glyph: .sunrise, key: "Chiama", isLive: true) { [router] in
            router.open(.call(.briefing))
        })
    }

    /// "Rispondi" on the lock screen. Called by the button and when the app comes in front: the second one finds nothing.
    func answered() {
        guard isActive, let date = AnsweredAlarm.take(from: defaults), AlarmPlan.isRecent(date, now: Date()) else { return }
        ringing = nil
        close()
        banners.dismiss()
        router.open(.call(.briefing))
    }

    /// The keys of the ringing page.
    func answer() {
        stopSound()
        close()
        router.open(isCall ? .call(.briefing) : .tab(.agenda))
    }

    func stop() {
        stopSound()
        close()
    }

    func snooze() {
        let minutes = ringing?.snoozeMinutes ?? snoozeMinutes
        guard let id = ringing?.id else { return close() }
        close()
        Task {
            if await snooze(id) { banners.show("Ti richiamo tra \(minutes) minuti", glyph: .clock) } else {
                banners.problem("Non riesco a richiamarti", "L'iPhone non ha accettato la sveglia.")
            }
        }
    }

    /// Stops this one and rings again later. The new one first: if it fails the alarm goes on ringing.
    @discardableResult
    func snooze(_ id: UUID) async -> Bool {
        if items.isEmpty { load() }
        return (try? await inOrder { [self] in
            let alarm = alarms.first { $0.nameInSystem == id } ?? alarm(extras[id]?.alarm)
            let date = Date().addingTimeInterval(Double(alarm?.snoozeMinutes ?? snoozeMinutes) * 60)
            try await ringExtra(for: alarm, at: date)
            hasRung(id)
            ringer.stop(id)
            drop(id)
            if ringing?.id == id { ringing = nil }
            return true
        }) ?? false
    }

    /// A real alarm in ten seconds: the only proof that permission, volume and sound are right.
    func test() async throws {
        try await inOrder { [self] in
            guard await isAllowed(asks: true) else {
                isRefused = true
                return
            }
            try await ringExtra(for: nil, at: Date().addingTimeInterval(10))
        }
    }

    private func ringExtra(for alarm: AlarmSpec?, at date: Date) async throws {
        let id = UUID()
        try await ringer.schedule(ring(id, for: alarm, when: .date(date)))
        extras[id] = Extra(alarm: alarm?.id, date: date)
        keepExtras()
    }

    private func drop(_ id: UUID) {
        guard extras.removeValue(forKey: id) != nil else { return }
        ringer.cancel(id)
        keepExtras()
    }

    private func keepExtras() { defaults.set(try? JSONEncoder().encode(extras), forKey: Key.extras) }

    private func stopSound() {
        if let id = ringing?.id { ringer.stop(id) }
        ringing = nil
    }

    private func close() { if router.cover == .ringing { router.cover = nil } }

    // MARK: Claude

    /// alarms_list, alarm_add, alarm_set_enabled, alarm_delete (docs/api.md).
    func perform(_ op: String, _ args: JSONValue) async throws -> JSONValue {
        switch op {
        case "alarms_list":
            return ["alarms": .array(alarms.map { alarm in
                ["id": .string(alarm.id.uuidString.lowercased()), "hour": .number(Double(alarm.hour)), "minute": .number(Double(alarm.minute)),
                 "weekdays": .array(alarm.weekdays.sorted().map { .number(Double($0)) }), "label": .string(alarm.label), "enabled": .bool(alarm.enabled && !isRefused)]
            })]
        case "alarm_add":
            let alarm = try Self.new(args, sound: sound, snooze: snoozeMinutes)
            try await claude { try await self.put(alarm) }
            guard !isRefused else {
                try? await delete(alarm.id)
                throw PhoneActionError.notAuthorized
            }
            tell(alarm, "Sveglia aggiunta da Claude") { try await $0.delete(alarm.id) }
            return ["id": .string(alarm.id.uuidString.lowercased())]
        case "alarm_set_enabled":
            guard let on = args["enabled"]?.bool else { throw PhoneActionError.invalid }
            let alarm = try find(args)
            try await claude { try await self.setEnabled(alarm.id, on) }
            if on, isRefused { throw PhoneActionError.notAuthorized }
            tell(alarm, on ? "Accesa da Claude" : "Spenta da Claude") { try await $0.setEnabled(alarm.id, alarm.enabled) }
            return [:]
        case "alarm_delete":
            let alarm = try find(args)
            try await claude { try await self.delete(alarm.id) }
            tell(alarm, "Eliminata da Claude") { try await $0.put(alarm) }
            return [:]
        default: throw PhoneActionError.invalid
        }
    }

    static func new(_ args: JSONValue, sound: String, snooze: Int) throws -> AlarmSpec {
        guard let hour = args["hour"]?.int, let minute = args["minute"]?.int, (0..<24).contains(hour), (0..<60).contains(minute) else { throw PhoneActionError.invalid }
        let days = args["weekdays"]?.array?.compactMap(\.int) ?? []
        guard days.allSatisfy((1...7).contains) else { throw PhoneActionError.invalid }
        let label = (args["label"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return AlarmSpec(hour: hour, minute: minute, weekdays: Set(days).sorted(), label: String(label.prefix(60)), sound: sound, snoozeMinutes: snooze)
    }

    private func find(_ args: JSONValue) throws -> AlarmSpec {
        guard let id = args["id"]?.string.flatMap(UUID.init(uuidString:)) else { throw PhoneActionError.invalid }
        guard let alarm = alarm(id) else { throw PhoneActionError.notFound }
        return alarm
    }

    private func claude<T>(_ work: () async throws -> T) async throws {
        do { _ = try await work() } catch let error as PhoneActionError { throw error } catch { throw PhoneActionError.failed }
    }

    /// Something was done, with the way back.
    func tell(_ alarm: AlarmSpec, _ detail: String, undo: @escaping (AlarmService) async throws -> Void) {
        banners.show(Banners.Banner(title: "\(AlarmWords.time(hour: alarm.hour, minute: alarm.minute)), \(AlarmWords.line(alarm))", detail: detail, glyph: .alarms, key: "Annulla") { [weak self] in
            guard let self else { return }
            Task {
                do { try await undo(self) } catch { self.banners.problem("Non riesco ad annullare", (error as? AlarmProblem)?.message) }
            }
        })
    }
}
