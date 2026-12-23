import AVFoundation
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
    @ObservationIgnored weak var app: AppModel? {
        didSet {
            app?.connection.onChange { [weak self] state in if state == .online { self?.live?.connectionIsBack() } }
            app?.dictation.isCallActive = { [weak self] in self?.isActive ?? false }
        }
    }
    /// What the call really does; nil for the still pictures.
    @ObservationIgnored private var live: LiveCall?

    /// `chat`: the call is about this chat of the PC, Claude reads it first.
    func start(_ kind: CallKind, chat: String? = nil) {
        guard self.kind == nil else {
            isExpanded = true
            if let chat { read(chat: chat) }
            return
        }
        guard let app else { return }
        app.dictation.stop()
        app.voices.stop()
        self.kind = kind
        isExpanded = true
        scene = CallScene()
        if let sample = CallSamples.scene(LaunchOptions.step) {
            scene = sample
            return
        }
        let live = LiveCall(kind, chat: chat, app: app)
        self.live = live
        live.onScene = { [weak self] new in if let self, scene != new { scene = new } }
        live.onEnd = { [weak self] in self?.ended($0) }
        meter.claude = { [weak live] in live?.claudeLevel ?? 0 }
        meter.user = { [weak live] in live?.userLevel ?? 0 }
        live.start()
    }

    func hangUp() {
        if let live { live.hangUp() } else { ended(nil) }
    }

    /// `reason`: when it was not the user who hung up.
    private func ended(_ reason: String?) {
        live = nil
        meter.claude = { 0 }
        meter.user = { 0 }
        kind = nil
        isExpanded = false
        if let reason { app?.banners.show("Chiamata finita", reason == "Chiamata finita." ? nil : reason, glyph: .hangup) }
    }

    /// Written instead of spoken.
    func say(_ text: String) { live?.say(text) }

    /// Stops Claude's voice, and what it was doing for this answer.
    func interrupt() { live?.interrupt() }

    /// The buttons of the approval on screen.
    func answer(_ allow: Bool) { live?.answer(allow) }

    func mute(_ on: Bool) {
        if let live { live.mute(on) } else { scene.isMuted = on }
    }

    /// What Claude must look at from now on.
    func look(at sight: CallScene.Sight) {
        if let live { live.look(at: sight) } else { scene.sight = sight }
    }

    /// What Claude looks through while `scene.sight` is `.camera`, to show it on screen too.
    var camera: AVCaptureSession? { live?.camera }

    /// "Leggi questa chat", from the list of the chats.
    func read(chat id: String) { live?.read(chat: id) }

    /// After `lost`.
    func retry() { live?.retry() }
}
