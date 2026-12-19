import AlarmKit
import AppIntents
import Foundation
import SwiftUI

struct CallAlarmMetadata: AlarmMetadata {
    var caller: String
}

/// System alarms through AlarmKit: they ring like the clock app, also in silent mode and with the app closed.
/// "Rispondi" opens the app on the call screen with the day's briefing.
enum AlarmScheduler {
    static func requestAuthorization() async -> Bool {
        let manager = AlarmManager.shared
        switch manager.authorizationState {
        case .authorized: return true
        case .denied: return false
        default:
            return (try? await manager.requestAuthorization()) == .authorized
        }
    }

    static func schedule(_ alarm: AlarmEntry) async throws {
        cancel(alarm.id)
        guard alarm.enabled else { return }
        guard await requestAuthorization() else { return }

        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: "Chiamata da \(alarm.caller)"),
            stopButton: AlarmButton(text: "Rifiuta", textColor: .white, systemImageName: "phone.down.fill"),
            secondaryButton: AlarmButton(text: "Rispondi", textColor: .black, systemImageName: "phone.fill"),
            secondaryButtonBehavior: .custom)
        let attributes = AlarmAttributes<CallAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: CallAlarmMetadata(caller: alarm.caller),
            tintColor: Theme.primary)

        let time = Alarm.Schedule.Relative.Time(hour: alarm.hour, minute: alarm.minute)
        let recurrence: Alarm.Schedule.Relative.Recurrence = alarm.weekdays.isEmpty
            ? .never
            : .weekly(alarm.weekdays.compactMap(localeWeekday))
        let configuration = AlarmManager.AlarmConfiguration(
            schedule: .relative(.init(time: time, repeats: recurrence)),
            attributes: attributes,
            secondaryIntent: AnswerCallIntent(caller: alarm.caller),
            sound: .named(alarm.sound))
        _ = try await AlarmManager.shared.schedule(id: alarm.id, configuration: configuration)
    }

    static func cancel(_ id: UUID) {
        try? AlarmManager.shared.cancel(id: id)
    }

    private static func localeWeekday(_ calendarWeekday: Int) -> Locale.Weekday? {
        switch calendarWeekday {
        case 1: .sunday
        case 2: .monday
        case 3: .tuesday
        case 4: .wednesday
        case 5: .thursday
        case 6: .friday
        case 7: .saturday
        default: nil
        }
    }
}

/// "Rispondi" on the alarm: remembers the caller and opens the app, which shows the answered call.
struct AnswerCallIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Rispondi alla sveglia"
    static var openAppWhenRun = true

    @Parameter(title: "Chiamante") var caller: String

    init() { caller = "YNA Assistant" }
    init(caller: String) { self.caller = caller }

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(caller, forKey: "pendingAnsweredAlarm")
        return .result()
    }
}
