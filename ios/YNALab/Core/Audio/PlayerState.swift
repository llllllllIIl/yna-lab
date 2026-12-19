import Foundation

/// What the PC-audio player should do, independent of AVFoundation so it can be tested.
struct PlayerState: Equatable {
    enum Mode: Equatable { case stopped, playing, interrupted }
    enum Event { case userPlay, userStop, interruptionBegan, interruptionEnded(shouldResume: Bool), streamFailed }
    enum Action: Equatable { case none, start, stop, restart }

    private(set) var mode: Mode = .stopped

    mutating func handle(_ event: Event) -> Action {
        switch (mode, event) {
        case (_, .userPlay):
            mode = .playing
            return .start
        case (_, .userStop):
            mode = .stopped
            return .stop
        case (.playing, .interruptionBegan):
            mode = .interrupted
            return .none
        case (.interrupted, .interruptionEnded(let resume)):
            mode = resume ? .playing : .stopped
            return resume ? .restart : .stop
        case (.playing, .streamFailed):
            return .restart
        default:
            return .none
        }
    }
}
