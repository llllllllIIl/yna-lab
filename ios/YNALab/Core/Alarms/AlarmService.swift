import Foundation
import Observation
import SwiftData

/// The alarms: they ring like a call from Claude, also with the app closed.
@MainActor
@Observable
final class AlarmService {
    @ObservationIgnored private let store: ModelContainer
    @ObservationIgnored private let router: Router

    init(store: ModelContainer, router: Router) {
        self.store = store
        self.router = router
    }

    func start() {}
    func becameActive() {}

    /// alarms_list, alarm_add, alarm_set_enabled, alarm_delete (docs/api.md).
    func perform(_ op: String, _ args: JSONValue) async throws -> JSONValue { throw PhoneActionError.invalid }
}
