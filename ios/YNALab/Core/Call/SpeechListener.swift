import AVFoundation
import Observation
import Speech

@MainActor
protocol CallListener: AnyObject {
    func start(onUtterance: @escaping (String) -> Void)
    func stop()
}

/// Continuous Italian speech recognition; a sentence ends after 1.2 s of silence.
@MainActor
@Observable
final class SpeechListener: CallListener {
    private(set) var partial = ""
    private(set) var listening = false
    var authorized = false

    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "it-IT"))
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var lastChange = Date()
    @ObservationIgnored private var silenceTimer: Timer?
    @ObservationIgnored private var onUtterance: ((String) -> Void)?

    static let silence: TimeInterval = 1.6

    func requestAuthorization() async -> Bool {
        let speech = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        let mic = await AVAudioApplication.requestRecordPermission()
        authorized = speech && mic
        return authorized
    }

    func start(onUtterance: @escaping (String) -> Void) {
        stop()
        guard let recognizer, recognizer.isAvailable else { return }
        self.onUtterance = onUtterance
        partial = ""

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        // Apple's server recognition is more accurate; on-device is used automatically when offline.
        request.requiresOnDeviceRecognition = false
        self.request = request

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        do { try engine.start() } catch { return }
        listening = true
        lastChange = Date()

        task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
            guard let text = result?.bestTranscription.formattedString else { return }
            Task { @MainActor in
                guard let self, self.listening else { return }
                if text != self.partial {
                    self.partial = text
                    self.lastChange = Date()
                }
            }
        }

        silenceTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkSilence() }
        }
    }

    private func checkSilence() {
        guard listening, !partial.trimmingCharacters(in: .whitespaces).isEmpty,
              Date().timeIntervalSince(lastChange) >= Self.silence else { return }
        let sentence = partial
        let callback = onUtterance
        stop()
        callback?(sentence)
    }

    func stop() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        listening = false
    }
}
