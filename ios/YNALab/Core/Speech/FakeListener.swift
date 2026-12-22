#if targetEnvironment(simulator)
@preconcurrency import AVFAudio
import Foundation

/// Hears what the launch options say, word by word, as if somebody spoke: `-step "say:Il_PC_è_lento;sì"`.
/// Every sentence waits for Claude to listen; one that begins with "!" is said over Claude's voice.
@MainActor
final class FakeListener: Listener {
    var onText: (String) -> Void = { _ in }
    var onFailure: (Error) -> Void = { _ in }
    let sink: @Sendable (AVAudioPCMBuffer) -> Void = { _ in }

    /// Tells whether a sentence can begin now; `over`: while Claude is talking.
    var isMyTurn: (_ over: Bool) -> Bool = { _ in true }
    /// The voice itself, before its words.
    var onVoice: (_ over: Bool) -> Void = { _ in }

    private var speech: Task<Void, Never>?
    private var words = ""
    private let sentences: [String]

    init(_ script: String? = nil) {
        let step = script ?? LaunchOptions.step ?? ""
        sentences = step.hasPrefix("say:") ? step.dropFirst(4).replacingOccurrences(of: "_", with: " ").split(separator: ";").map(String.init) : []
    }

    func start() async throws {
        speech = Task { [weak self] in
            for sentence in self?.sentences ?? [] {
                let over = sentence.hasPrefix("!")
                await self?.wait(over: over)
                await self?.say(over ? String(sentence.dropFirst()) : sentence, over: over)
            }
        }
    }

    private func wait(over: Bool) async {
        // It must be our turn for a while: between two sentences of Claude there is a moment of silence.
        var since: Date?
        while !Task.isCancelled {
            if isMyTurn(over) { since = since ?? Date() } else { since = nil }
            if let since, Date().timeIntervalSince(since) > (over ? 0.8 : 1.1) { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func say(_ sentence: String, over: Bool = false) async {
        onVoice(over)
        for word in sentence.split(separator: " ") {
            try? await Task.sleep(for: .milliseconds(170))
            guard !Task.isCancelled else { return }
            words += words.isEmpty ? String(word) : " \(word)"
            onVoice(over)
            onText(words)
        }
        while !words.isEmpty, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
    }

    func settle(within limit: Duration) async -> String { words }
    func forget() { words = "" }
    func stop() { speech?.cancel() }
}
#endif
