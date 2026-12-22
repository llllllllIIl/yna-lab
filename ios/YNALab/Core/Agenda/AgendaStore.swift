import Foundation
import Observation
import SwiftData

/// The user's appointments, on this phone only.
@MainActor
@Observable
final class AgendaStore {
    @ObservationIgnored private let store: ModelContainer
    @ObservationIgnored private let notifications: PhoneNotifications

    init(store: ModelContainer, notifications: PhoneNotifications) {
        self.store = store
        self.notifications = notifications
    }

    /// The appointments Claude knows during a call (docs/api.md, Context.agenda).
    func forClaude(now: Date) -> [JSONValue] { [] }

    /// agenda_list, agenda_add, agenda_update, agenda_delete (docs/api.md).
    func perform(_ op: String, _ args: JSONValue) throws -> JSONValue { throw PhoneActionError.invalid }
}
