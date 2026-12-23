@preconcurrency import AVFAudio
import Foundation
import Observation

/// Words spoken into a field: an answer to a chat, an appointment.
@MainActor
@Observable
final class Dictation {
    private(set) var isOn = false
    /// 0…1, the voice now.
    private(set) var level = 0.0

    /// Told before every start: the call has the microphone.
    @ObservationIgnored var isCallActive: () -> Bool = { false }
    @ObservationIgnored var problem: (_ title: String, _ detail: String?) -> Void = { _, _ in }

    @ObservationIgnored private let sound: AudioSessionOwner
    @ObservationIgnored private var engine: VoiceEngine?
    @ObservationIgnored private var listener: (any Listener)?
    @ObservationIgnored private var lease: AudioSessionOwner.Lease?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var turn = EndOfTurn()
    /// Changes at every start and stop: what comes late from an older one is ignored.
    @ObservationIgnored private var round = 0

    /// Silence after which it stops: longer than a pause to think, and longer still before the first word.
    private static let pause = 2.5, patience = 7.0

    init(sound: AudioSessionOwner) { self.sound = sound }

    /// `text` receives all the words said so far, again and again, until it is stopped or the user is silent.
    func start(text: @escaping @MainActor (String) -> Void) {
        guard !isOn else { return }
        guard !isCallActive() else { return problem("Sei in chiamata con Claude", "Per dettare qui, prima riattacca.") }
        isOn = true
        round += 1
        work = Task { [round] in await listen(round, text) }
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        level = 0
        round += 1
        work?.cancel()
        work = nil
        listener?.stop()
        listener = nil
        let oldEngine = engine, oldLease = lease
        engine = nil
        lease = nil
        Task {
            await oldEngine?.stop()
            sound.release(oldLease)
        }
    }

    private func listen(_ mine: Int, _ text: @escaping @MainActor (String) -> Void) async {
        let ear = Ear()
        turn = EndOfTurn()
        let started = Date()
        func now() -> TimeInterval { Date().timeIntervalSince(started) }
        do {
            #if targetEnvironment(simulator)
            let listener = FakeListener("say:Va benissimo la versione con l'ora blu")
            try await listener.start()
            #else
            guard await AVAudioApplication.requestRecordPermission() else { throw ListenerFailure.notAllowed }
            let listener = try await Listeners.start()
            guard mine == round else { return listener.stop() }
            lease = try sound.take(.dictation) { [weak self] paused in if paused { self?.stop() } }
            let engine = VoiceEngine(.microphone)
            self.engine = engine
            ear.connect(listener.sink)
            ear.listen(.open)
            engine.onMicrophone = { ear.hear($0) }
            engine.onNeedsRestart = { [weak self] in self?.stop() }
            try await engine.start()
            #endif
            guard mine == round else { return listener.stop() }
            self.listener = listener
            ear.onVoice = { [weak self] in self?.turn.voice(at: Date().timeIntervalSince(started)) }
            listener.onFailure = { [weak self] _ in self?.stop() }
            listener.onText = { [weak self] words in
                guard let self, mine == round else { return }
                turn.heard(words, at: Date().timeIntervalSince(started))
                text(HeardText.corrected(words))
            }
            var lastWords = "", quietSince = now()
            while mine == round, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(60))
                level = ear.level
                if turn.text != lastWords || turn.lastVoice > quietSince, !turn.text.isEmpty { (lastWords, quietSince) = (turn.text, now()) }
                guard now() - quietSince > (turn.text.isEmpty ? Self.patience : Self.pause) else { continue }
                if !turn.text.isEmpty {
                    let last = await listener.settle(within: .milliseconds(500))
                    if mine == round, !last.isEmpty { text(HeardText.corrected(last)) }
                }
                break
            }
        } catch {
            guard mine == round else { return }
            PhoneLog.warning(.audio, "dictation did not start", ["error": String(describing: error).prefix(120).description])
            if case ListenerFailure.notAllowed = error {
                problem("Il microfono è spento per YNA Lab", "Si accende in Impostazioni, App, YNA Lab.")
            } else {
                problem("Non riesco ad ascoltarti", "Riprova tra un momento, oppure scrivi.")
            }
        }
        if mine == round { stop() }
    }
}
