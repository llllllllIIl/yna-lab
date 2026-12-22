import Foundation
import Observation

/// The call with Claude. It lives above the whole app: the user can shrink it and look at something else.
@MainActor
@Observable
final class CallCenter {
    /// nil when there is no call.
    private(set) var kind: CallKind?
    /// Fills the screen; otherwise it is a bar above the tabs.
    var isExpanded = false
    var scene = CallScene()

    var isActive: Bool { kind != nil }

    @ObservationIgnored let meter = CallMeter()
    @ObservationIgnored weak var app: AppModel?

    /// `chat`: the call is about this chat of the PC, Claude reads it first.
    func start(_ kind: CallKind, chat: String? = nil) {
        guard self.kind == nil else { isExpanded = true; return }
        self.kind = kind
        isExpanded = true
        scene = CallScene()
        if let sample = CallSamples.scene(LaunchOptions.step) {
            scene = sample
            return
        }
    }

    func hangUp() {
        kind = nil
        isExpanded = false
    }

    /// Written instead of spoken.
    func say(_ text: String) {}

    /// Stops Claude's voice, and what it was doing for this answer.
    func interrupt() {}

    /// The buttons of the approval on screen.
    func answer(_ allow: Bool) {}

    func mute(_ on: Bool) { scene.isMuted = on }

    /// What Claude must look at from now on.
    func look(at sight: CallScene.Sight) { scene.sight = sight }

    /// "Leggi questa chat", from the list of the chats.
    func read(chat id: String) {}

    /// After `lost`.
    func retry() {}
}
