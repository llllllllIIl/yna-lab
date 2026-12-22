import Foundation
import Observation

/// The PC's music: what plays, the buttons, and the PC's sound on the phone.
@MainActor
@Observable
final class MusicModel {
    /// The PC's sound comes out of the phone.
    private(set) var isListening = false

    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private let events: EventStream
    @ObservationIgnored private let sound: AudioSessionOwner

    init(connection: Connection, events: EventStream, sound: AudioSessionOwner) {
        self.connection = connection
        self.events = events
        self.sound = sound
    }
}
