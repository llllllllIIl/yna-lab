import Foundation
import Observation

/// Words spoken into a field: an answer to a chat, an appointment.
@MainActor
@Observable
final class Dictation {
    private(set) var isOn = false
    /// 0…1, the voice now.
    private(set) var level = 0.0

    @ObservationIgnored private let sound: AudioSessionOwner

    init(sound: AudioSessionOwner) { self.sound = sound }

    /// `text` receives all the words said so far, again and again, until it is stopped or the user is silent.
    func start(text: @escaping @MainActor (String) -> Void) { isOn = true }

    func stop() { isOn = false }
}
