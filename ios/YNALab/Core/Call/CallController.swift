import Foundation
import Observation

/// The voice call: listen → send to Claude → read the answer aloud → listen again.
/// Permission requests become a spoken question answered with "sì" / "no".
@MainActor
@Observable
final class CallController {
    enum Phase: Equatable {
        case idle, listening, thinking, speaking
        case asking(id: String, summary: String)
        case ended
    }

    private(set) var phase: Phase = .idle
    private(set) var status = ""
    private(set) var transcript: [(who: String, text: String)] = []
    var muted = false {
        didSet { muted ? listener.stop() : (phase == .listening ? listen() : ()) }
    }

    let mode: String
    var screen = 0
    var agenda: [[String: Any]] = []

    @ObservationIgnored private let chat: CallChat
    @ObservationIgnored private let speaker: CallSpeaker
    @ObservationIgnored private let listener: CallListener
    @ObservationIgnored private var sessionId: String?
    @ObservationIgnored private var pendingSpeech = 0
    @ObservationIgnored private var runFinished = true
    @ObservationIgnored private var askedAgain = false

    init(mode: String, chat: CallChat, speaker: CallSpeaker, listener: CallListener) {
        self.mode = mode
        self.chat = chat
        self.speaker = speaker
        self.listener = listener
        chat.onEvent = { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
    }

    func start(greeting: String) {
        chat.connect()
        say(greeting)
    }

    /// Starts by sending a message instead of greeting (morning briefing: Claude speaks first).
    func start(sending text: String) {
        chat.connect()
        phase = .thinking
        status = "Claude sta preparando il buongiorno…"
        runFinished = false
        chat.send(text: text, mode: mode, screen: screen, sessionId: sessionId, agenda: agenda)
    }

    func hangUp() {
        chat.stop()
        chat.disconnect()
        listener.stop()
        speaker.stopSpeaking()
        phase = .ended
    }

    // MARK: Listening

    private func listen() {
        guard phase != .ended, !muted else { return }
        if case .asking = phase {} else { phase = .listening }
        status = "Ti ascolto…"
        listener.start { [weak self] text in
            MainActor.assumeIsolated { self?.heard(text) }
        }
    }

    func heard(_ text: String) {
        transcript.append(("Tu", text))
        if case .asking(let id, _) = phase {
            switch VoiceConsent.parse(text) {
            case true?:
                chat.respond(permissionId: id, allow: true)
                phase = .thinking
                say("Ok.", thenListen: false)
            case false?:
                chat.respond(permissionId: id, allow: false)
                phase = .thinking
                say("Va bene, non lo faccio.", thenListen: false)
            case nil:
                if askedAgain {
                    chat.respond(permissionId: id, allow: false)
                    phase = .thinking
                    say("Non ho capito, quindi non lo faccio.", thenListen: false)
                } else {
                    askedAgain = true
                    say("Scusa, non ho capito. Rispondi sì o no.")
                }
            }
            return
        }
        phase = .thinking
        status = "Claude sta pensando…"
        runFinished = false
        chat.send(text: text, mode: mode, screen: screen, sessionId: sessionId, agenda: agenda)
    }

    // MARK: Claude's side

    func handle(_ event: ChatEvent) {
        guard phase != .ended else { return }
        switch event {
        case .started(let id):
            sessionId = id
        case .text(let text):
            transcript.append(("Claude", text))
            let spoken = SpeechText.clean(text)
            if !spoken.isEmpty { say(spoken, thenListen: false) }
        case .toolUse(let name, _):
            status = name.contains("screenshot") ? "Claude sta guardando lo schermo…" : "Claude sta lavorando…"
        case .permission(let id, let tool, let summary):
            askedAgain = false
            phase = .asking(id: id, summary: summary)
            say(SpeechText.permissionQuestion(tool: tool))
        case .done(let id, _):
            if let id { sessionId = id }
            runFinished = true
            listenIfIdle()
        case .error(let message):
            runFinished = true
            say("C'è un problema: \(message).")
        case .busy:
            say("Sto ancora finendo la richiesta di prima.", thenListen: false)
        }
    }

    // MARK: Speaking

    private func say(_ text: String, thenListen: Bool = true) {
        listener.stop()
        if case .asking = phase {} else { phase = .speaking }
        pendingSpeech += 1
        speaker.speak(text) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingSpeech -= 1
                if thenListen { self.listenIfIdle(force: true) } else { self.listenIfIdle() }
            }
        }
    }

    /// Back to listening once nothing is being said and Claude has finished (or a question is pending).
    private func listenIfIdle(force: Bool = false) {
        guard pendingSpeech == 0, phase != .ended else { return }
        if case .asking = phase { listen(); return }
        if runFinished || force { listen() }
    }
}
