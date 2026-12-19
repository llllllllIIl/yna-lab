import AVFoundation
import Observation

@MainActor
protocol CallSpeaker: AnyObject {
    func speak(_ text: String, completion: @escaping () -> Void)
    func stopSpeaking()
}

/// Italian voice of the assistant. `mouth` (0…1) moves with every word for the avatar.
@MainActor
@Observable
final class Speaker: NSObject, CallSpeaker, AVSpeechSynthesizerDelegate {
    private(set) var mouth: Double = 0
    private(set) var speaking = false

    @ObservationIgnored private let synth = AVSpeechSynthesizer()
    @ObservationIgnored private var completions: [ObjectIdentifier: () -> Void] = [:]
    @ObservationIgnored private var mouthTask: Task<Void, Never>?

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Italian voices installed on the phone, best quality first (Premium > Enhanced > default).
    static var italianVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("it") && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { $0.quality.rawValue != $1.quality.rawValue ? $0.quality.rawValue > $1.quality.rawValue : $0.name < $1.name }
    }

    /// The voice chosen in "Chiamate", otherwise the best Italian one installed.
    static var voice: AVSpeechSynthesisVoice? {
        if let id = UserDefaults.standard.string(forKey: "claudeVoice"), let chosen = AVSpeechSynthesisVoice(identifier: id) {
            return chosen
        }
        return italianVoices.first ?? AVSpeechSynthesisVoice(language: "it-IT")
    }

    static func qualityName(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality {
        case .premium: "Premium"
        case .enhanced: "Migliorata"
        default: "Base"
        }
    }

    func speak(_ text: String, completion: @escaping () -> Void) {
        let u = AVSpeechUtterance(string: text)
        u.voice = Self.voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        u.pitchMultiplier = 1.0
        u.prefersAssistiveTechnologySettings = true
        completions[ObjectIdentifier(u)] = completion
        synth.speak(u)
    }

    func stopSpeaking() {
        synth.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        MainActor.assumeIsolated { speaking = true; startMouth() }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString r: NSRange, utterance u: AVSpeechUtterance) {
        MainActor.assumeIsolated { mouth = Double.random(in: 0.65...1) }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        MainActor.assumeIsolated { finish(u) }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        MainActor.assumeIsolated { finish(u) }
    }

    private func finish(_ u: AVSpeechUtterance) {
        let completion = completions.removeValue(forKey: ObjectIdentifier(u))
        if !synth.isSpeaking {
            speaking = false
            mouthTask?.cancel()
            mouth = 0
        }
        completion?()
    }

    /// Between words the mouth closes a little, so it keeps "talking".
    private func startMouth() {
        mouthTask?.cancel()
        mouthTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.speaking {
                self.mouth = max(0.08, self.mouth * 0.55)
                try? await Task.sleep(for: .milliseconds(70))
            }
        }
    }
}
