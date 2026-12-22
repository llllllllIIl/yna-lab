import Foundation
import Observation

/// The PC's music: what plays, the buttons, and the PC's sound on the phone.
@MainActor
@Observable
final class MusicModel {
    /// The PC's sound comes out of the phone, or is about to.
    private(set) var isListening = false
    /// How loud it is on the phone, 0…1, apart from the iPhone's own volume.
    var loudness = 1.0

    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private let events: EventStream
    @ObservationIgnored private let sound: AudioSessionOwner
    @ObservationIgnored private let banners: Banners

    init(connection: Connection, events: EventStream, sound: AudioSessionOwner, banners: Banners) {
        self.connection = connection
        self.events = events
        self.sound = sound
        self.banners = banners
    }

    /// The switches "Ascolta sul telefono" and "Audio sul telefono". Problems are told by a message.
    func listen(_ on: Bool) { isListening = on }
}
