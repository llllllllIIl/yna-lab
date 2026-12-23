import AlarmKit
import AppIntents
import Foundation
import SwiftUI

/// What rings: the alarms of iOS, or a pretend one for the tests and the pictures.
@MainActor
protocol AlarmRinger: AnyObject {
    /// nil: never asked.
    var isAllowed: Bool? { get }
    func askPermission() async -> Bool
    /// Every alarm the system has for this app; true: it is ringing now.
    func alarms() throws -> [UUID: Bool]
    /// When the system will ring it; nil if it does not say.
    func time(of id: UUID) -> AlarmRing.When?
    func schedule(_ ring: AlarmRing) async throws
    func cancel(_ id: UUID)
    func stop(_ id: UUID)
    /// Something changed in the system: an alarm rang, was stopped, or the permission changed.
    func changes() -> AsyncStream<Void>
}

struct AlarmRing: Equatable, Sendable {
    enum When: Equatable, Sendable {
        case date(Date)
        /// At the next time the clock says so, and again on those days.
        case clock(hour: Int, minute: Int, weekdays: [Int])
    }

    let id: UUID
    /// The alarm it belongs to; nil for a test.
    let alarm: UUID?
    let when: When
    let title: String
    let sound: String
    /// "Rispondi" opens the call with Claude; otherwise the second key calls back later.
    let isCall: Bool
    let snoozeMinutes: Int
}

enum AlarmProblem: Error, Equatable {
    case tooMany, failed

    var message: String {
        switch self {
        case .tooMany: "L'iPhone non accetta altre sveglie. Eliminane una e riprova."
        case .failed: "L'iPhone non ha accettato la sveglia. Riprova."
        }
    }
}

/// Alarms through AlarmKit: they ring like the ones of the clock, also in silent mode and with the app closed.
@MainActor
final class SystemRinger: AlarmRinger {
    private var manager: AlarmManager { .shared }

    var isAllowed: Bool? {
        switch manager.authorizationState {
        case .authorized: true
        case .denied: false
        default: nil
        }
    }

    func askPermission() async -> Bool { (try? await manager.requestAuthorization()) == .authorized }

    func alarms() throws -> [UUID: Bool] {
        Dictionary(try manager.alarms.map { ($0.id, $0.state == .alerting) }) { first, _ in first }
    }

    func time(of id: UUID) -> AlarmRing.When? {
        switch (try? manager.alarms)?.first(where: { $0.id == id })?.schedule {
        case .fixed(let date): return .date(date)
        case .relative(let clock):
            var weekdays: [Int] = []
            if case .weekly(let days) = clock.repeats { weekdays = (1...7).filter { number in Self.weekday(number).map { days.contains($0) } ?? false } }
            return .clock(hour: clock.time.hour, minute: clock.time.minute, weekdays: weekdays)
        default: return nil
        }
    }

    func schedule(_ ring: AlarmRing) async throws {
        let attributes = AlarmAttributes<CallAlarmMetadata>(presentation: AlarmPresentation(alert: Self.alert(ring)), metadata: CallAlarmMetadata(caller: "Claude"), tintColor: Theme.neon)
        let schedule: Alarm.Schedule = switch ring.when {
        case .date(let date): .fixed(date)
        case .clock(let hour, let minute, let weekdays):
            .relative(.init(time: .init(hour: hour, minute: minute), repeats: weekdays.isEmpty ? .never : .weekly(weekdays.compactMap(Self.weekday))))
        }
        do {
            if ring.isCall {
                _ = try await manager.schedule(id: ring.id, configuration: AlarmManager.AlarmConfiguration(
                    schedule: schedule, attributes: attributes, secondaryIntent: AnswerCallIntent(ring), sound: .named(ring.sound)))
            } else {
                _ = try await manager.schedule(id: ring.id, configuration: AlarmManager.AlarmConfiguration(
                    schedule: schedule, attributes: attributes, secondaryIntent: SnoozeIntent(ring), sound: .named(ring.sound)))
            }
        } catch AlarmManager.AlarmError.maximumLimitReached {
            throw AlarmProblem.tooMany
        } catch {
            PhoneLog.error(.life, "alarm not scheduled", ["error": String(describing: error).prefix(200).description])
            throw AlarmProblem.failed
        }
    }

    private static func alert(_ ring: AlarmRing) -> AlarmPresentation.Alert {
        let title = LocalizedStringResource(stringLiteral: ring.title)
        let second = ring.isCall ? AlarmButton(text: "Rispondi", textColor: .black, systemImageName: "phone.fill")
            : AlarmButton(text: "Tra \(ring.snoozeMinutes) minuti", textColor: .black, systemImageName: "clock.arrow.circlepath")
        if #available(iOS 26.1, *) { return .init(title: title, secondaryButton: second, secondaryButtonBehavior: .custom) }
        return .init(title: title, stopButton: AlarmButton(text: "Ferma", textColor: .white, systemImageName: "stop.fill"), secondaryButton: second, secondaryButtonBehavior: .custom)
    }

    func cancel(_ id: UUID) { try? manager.cancel(id: id) }
    func stop(_ id: UUID) { try? manager.stop(id: id) }

    func changes() -> AsyncStream<Void> {
        let manager = manager
        return AsyncStream { stream in
            let alarms = Task { for await _ in manager.alarmUpdates { stream.yield() } }
            let permission = Task { for await _ in manager.authorizationUpdates { stream.yield() } }
            stream.onTermination = { _ in
                alarms.cancel()
                permission.cancel()
            }
        }
    }

    private static func weekday(_ number: Int) -> Locale.Weekday? {
        [1: .sunday, 2: .monday, 3: .tuesday, 4: .wednesday, 5: .thursday, 6: .friday, 7: .saturday][number]
    }
}

struct CallAlarmMetadata: AlarmMetadata {
    var caller: String
}

/// "Rispondi" on the lock screen: stops the sound and opens the app on the call. It must never fail, or the alarm rings on.
struct AnswerCallIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Rispondi alla sveglia"
    static var openAppWhenRun = true
    static var isDiscoverable = false

    @Parameter(title: "Sveglia") var ring: String

    init() { ring = "" }
    init(_ ring: AlarmRing) { self.ring = ring.id.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: ring) { try? AlarmManager.shared.stop(id: id) }
        // Kept also on the disk: the app may still be starting.
        AnsweredAlarm.write(Date())
        AppModel.shared.alarms.answered()
        return .result()
    }
}

/// "Tra 9 minuti" on the lock screen, for alarms without the call: the app stays closed.
struct SnoozeIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Richiama la sveglia più tardi"
    static var openAppWhenRun = false
    static var isDiscoverable = false

    @Parameter(title: "Sveglia") var ring: String

    init() { ring = "" }
    init(_ ring: AlarmRing) { self.ring = ring.id.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: ring) { await AppModel.shared.alarms.snooze(id) }
        return .result()
    }
}

/// When "Rispondi" was touched, until the app takes it.
enum AnsweredAlarm {
    private static let key = "answeredAlarmAt"

    static func write(_ date: Date, in defaults: UserDefaults = .standard) { defaults.set(date.timeIntervalSince1970, forKey: key) }

    /// Only once.
    static func take(from defaults: UserDefaults = .standard) -> Date? {
        // Version 1 kept only the caller's name, without a time.
        defaults.removeObject(forKey: "pendingAnsweredAlarm")
        guard let time = defaults.object(forKey: key) as? Double else { return nil }
        defaults.removeObject(forKey: key)
        return Date(timeIntervalSince1970: time)
    }
}
