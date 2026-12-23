import EventKit
import Foundation
import Observation

/// The calendars of the iPhone, read only and only if the user switches them on.
@MainActor
@Observable
final class PhoneCalendar {
    private(set) var isOn: Bool
    /// Switched on here, but refused in the iPhone's settings.
    private(set) var isRefused = false
    /// Changes when something was changed in the iPhone's calendar.
    private(set) var version = 0

    @ObservationIgnored private lazy var store = EKEventStore()
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var known: [DateInterval: [AgendaEvent]] = [:]
    private static let key = "agendaPhoneCalendar"

    init() { isOn = UserDefaults.standard.bool(forKey: Self.key) }

    /// Also when the app comes back: the permission may have changed.
    func check() {
        guard isOn else { return }
        isRefused = EKEventStore.authorizationStatus(for: .event) != .fullAccess
        if !isRefused { watch() }
        forget()
    }

    func turn(_ on: Bool) async {
        isOn = on
        UserDefaults.standard.set(on, forKey: Self.key)
        if on, EKEventStore.authorizationStatus(for: .event) == .notDetermined { _ = try? await store.requestFullAccessToEvents() }
        isRefused = false
        check()
        forget()
    }

    func events(in range: DateInterval) -> [AgendaEvent] {
        _ = version
        guard isOn, !isRefused, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        if let events = known[range] { return events }
        let events = store.events(matching: store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)).map { event in
            AgendaEvent(entry: nil, title: event.title ?? "Senza titolo", start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                        notes: event.location ?? "", repeats: event.hasRecurrenceRules, calendar: event.calendar?.title ?? "Calendario")
        }
        if known.count > 40 { known = [:] }
        known[range] = events
        return events
    }

    private func forget() {
        known = [:]
        version += 1
    }

    private func watch() {
        guard watcher == nil else { return }
        watcher = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged).map({ _ in () }) { self?.forget() }
        }
    }
}
