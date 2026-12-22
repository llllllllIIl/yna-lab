import Foundation
import Observation

/// Claude's chats on the PC and what they want to tell the user, always up to date while the app is open.
@MainActor
@Observable
final class ClaudeInbox {
    private(set) var chats: [PCChat] = []
    private(set) var notices: [ChatNotice] = []
    private(set) var unread = 0

    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private let router: Router

    init(connection: Connection, events: EventStream, router: Router) {
        self.connection = connection
        self.router = router
        events.onEvent { [weak self] in self?.receive($0) }
    }

    private func receive(_ event: BridgeEvent) {
        if case .hello(let unread, let chats) = event {
            self.unread = unread
            self.chats = chats
        }
    }

    /// Asks iOS for a moment in the background to look for news.
    func scheduleRefresh() {}

    func refreshInBackground() async {}
}
