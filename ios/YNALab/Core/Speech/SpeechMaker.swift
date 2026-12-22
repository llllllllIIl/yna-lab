@preconcurrency import AVFAudio

/// Turns words into sound on the phone. `piece` receives the sound in `VoiceFormat.output` as soon as it exists, then nil once:
/// the sentence is complete, or nothing more will come.
@MainActor
protocol SpeechMaker: AnyObject {
    func make(_ text: String, piece: @escaping @MainActor (AVAudioPCMBuffer?) -> Void)
    /// Nobody wants what is being made any more.
    func cancel()
    /// The system's sound started again.
    func renew()
}

/// The voices of the iPhone. One for a whole call: it is slow to wake up.
@MainActor
final class PhoneVoice: SpeechMaker {
    /// AVFoundation gives its pieces on a thread of its own.
    private final class Job: @unchecked Sendable {
        private let converter = PCMConverter(output: VoiceFormat.output)
        private let lock = NSLock()
        private var isOver = false
        private let piece: @MainActor (AVAudioPCMBuffer?) -> Void

        init(_ piece: @escaping @MainActor (AVAudioPCMBuffer?) -> Void) { self.piece = piece }

        func start(_ utterance: AVSpeechUtterance, with synthesizer: AVSpeechSynthesizer) {
            synthesizer.write(utterance) { self.receive($0) }
        }

        private func receive(_ buffer: AVAudioBuffer) {
            // An empty buffer is the end.
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return finish() }
            guard let sound = lock.withLock({ isOver ? nil : converter.convert(pcm) }) else { return }
            deliver(sound)
        }

        func finish() {
            let first = lock.withLock { () -> Bool in
                defer { isOver = true }
                return !isOver
            }
            if first { deliver(nil) }
        }

        func silence() { lock.withLock { isOver = true } }

        private func deliver(_ sound: AVAudioPCMBuffer?) {
            DispatchQueue.main.async { MainActor.assumeIsolated { self.piece(sound) } }
        }
    }

    private var synthesizer = AVSpeechSynthesizer()
    private let voice: AVSpeechSynthesisVoice?
    private var jobs: [Job] = []

    /// `identifier`: a voice of the iPhone; nil or gone: the best Italian one.
    init(_ identifier: String?) {
        voice = identifier.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? Self.italian.first ?? AVSpeechSynthesisVoice(language: "it-IT")
    }

    func make(_ text: String, piece: @escaping @MainActor (AVAudioPCMBuffer?) -> Void) {
        let job = Job(piece)
        jobs.append(job)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.prefersAssistiveTechnologySettings = false
        job.start(utterance, with: synthesizer)
        // Some voices never say that they have finished.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4 + Double(text.count) / 20))
            job.finish()
            self?.jobs.removeAll { $0 === job }
        }
    }

    func cancel() {
        guard !jobs.isEmpty else { return }
        jobs.forEach { $0.silence() }
        jobs = []
        synthesizer.stopSpeaking(at: .immediate)
    }

    func renew() {
        cancel()
        synthesizer = AVSpeechSynthesizer()
    }

    /// The Italian voices of this iPhone worth hearing, best first, each name once.
    static var italian: [AVSpeechSynthesisVoice] {
        let all = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("it") && !$0.identifier.contains("eloquence") && $0.voiceTraits.isDisjoint(with: [.isNoveltyVoice, .isPersonalVoice]) }
            .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
        var names = Set<String>()
        // "Alice (Enhanced)" and "Alice" are the same person.
        return all.filter { names.insert(VoiceCatalog.plainName($0.name)).inserted }
    }
}

/// Speech without a voice, for the simulator of a cloud Mac: it lasts as long as the words would, and moves the mouth.
@MainActor
final class QuietVoice: SpeechMaker {
    private var round = 0

    func make(_ text: String, piece: @escaping @MainActor (AVAudioPCMBuffer?) -> Void) {
        let mine = round
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            guard mine == round else { return }
            piece(Self.murmur(seconds: max(0.5, Double(text.count) / 17)))
            piece(nil)
        }
    }

    func cancel() { round += 1 }
    func renew() { cancel() }

    /// Syllables: a low note that opens and closes four times a second.
    static func murmur(seconds: Double) -> AVAudioPCMBuffer? {
        let count = Int(seconds * VoiceFormat.output.sampleRate)
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: VoiceFormat.output, frameCapacity: AVAudioFrameCount(count)),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        for i in 0..<count {
            let t = Double(i) / VoiceFormat.output.sampleRate
            samples[i] = Float(0.3 * sin(2 * .pi * 150 * t) * abs(sin(2 * .pi * 2.1 * t)))
        }
        return buffer
    }
}

/// The voice of this phone, wherever the app runs.
@MainActor
enum PhoneSpeech {
    static func maker(_ voice: String?) -> any SpeechMaker {
        #if targetEnvironment(simulator)
        QuietVoice()
        #else
        PhoneVoice(voice)
        #endif
    }
}
