import Foundation
import Observation
import SwiftData

/// The alarms: they ring like a call from Claude, also with the app closed.
@MainActor
@Observable
final class AlarmService {
    @ObservationIgnored private let store: ModelContainer
    @ObservationIgnored private let router: Router
    @ObservationIgnored private let banners: Banners
    @ObservationIgnored private let notifications: PhoneNotifications

    init(store: ModelContainer, router: Router, banners: Banners, notifications: PhoneNotifications) {
        self.store = store
        self.router = router
        self.banners = banners
        self.notifications = notifications
    }

    func start() {}
    func becameActive() {}

    /// alarms_list, alarm_add, alarm_set_enabled, alarm_delete (docs/api.md).
    func perform(_ op: String, _ args: JSONValue) async throws -> JSONValue { throw PhoneActionError.invalid }
}
