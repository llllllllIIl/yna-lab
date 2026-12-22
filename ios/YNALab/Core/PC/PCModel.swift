import Foundation
import Observation

/// What the user can do to the PC, and how it is doing.
@MainActor
@Observable
final class PCModel {
    /// The monitors, the main one first; empty until the PC answered once.
    private(set) var screens: [ScreenInfo] = []

    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private let events: EventStream
    @ObservationIgnored private let banners: Banners

    init(connection: Connection, events: EventStream, banners: Banners) {
        self.connection = connection
        self.events = events
        self.banners = banners
    }
}
