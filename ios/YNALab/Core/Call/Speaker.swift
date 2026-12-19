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

    static var voice: AVSpeechSynthesisVoice? {
        let italian = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "it-IT" }
        return italian.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "it-IT")
    }

    func speak(_ text: String, completion: @escaping () -> Void) {
        let u = AVSpeechUtterance(string: text)
        u.voice = Self.voice
        u.rate = 0.52
        u.pitchMultiplier = 1.02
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
