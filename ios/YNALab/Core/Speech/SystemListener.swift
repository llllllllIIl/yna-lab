@preconcurrency import AVFAudio
import Speech

/// The recognizer of the older versions of iOS, for when the new one cannot be used. It listens for one minute at most, so it
/// starts again at every sentence and during long silences.
@MainActor
final class SystemListener: Listener {
    var onText: (String) -> Void = { _ in }
    var onFailure: (Error) -> Void = { _ in }
    let sink: @Sendable (AVAudioPCMBuffer) -> Void

    private let feed: Feed
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var finals = ""
    private var tail = ""
    private var isFinal = false
    private var isSettling = false
    private var round = 0
    private var failures = 0
    private var limit: Task<Void, Never>?

    init() {
        let feed = Feed()
        self.feed = feed
        sink = { feed.push($0) }
    }

    static func askPermission() async -> Bool {
        if SFSpeechRecognizer.authorizationStatus() != .notDetermined { return SFSpeechRecognizer.authorizationStatus() == .authorized }
        return await withCheckedContinuation { done in
            SFSpeechRecognizer.requestAuthorization { status in done.resume(returning: status == .authorized) }
        }
    }

    func start() async throws {
        guard await Self.askPermission() else { throw ListenerFailure.notAllowed }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "it-IT")), recognizer.isAvailable else { throw ListenerFailure.notAvailable }
        self.recognizer = recognizer
        listen()
    }

    private func listen() {
        guard let recognizer else { return }
        round += 1
        isFinal = false
        let mine = round
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = HeardText.hints
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        task = Self.begin(recognizer, request) { [weak self] text, isFinal, code in self?.receive(text, isFinal, code, of: mine) }
        feed.use(request)
        limit?.cancel()
        limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            // Never in the middle of a sentence.
            while let self, !Task.isCancelled, !tail.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard let self, !Task.isCancelled else { return }
            startOver()
        }
    }

    /// Outside the main actor: the answers come on a queue of the system.
    private nonisolated static func begin(_ recognizer: SFSpeechRecognizer, _ request: SFSpeechAudioBufferRecognitionRequest,
                                          _ handler: @escaping @MainActor @Sendable (String?, Bool, Int?) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString, isFinal = result?.isFinal ?? false, code = (error as NSError?)?.code
            DispatchQueue.main.async { MainActor.assumeIsolated { handler(text, isFinal, code) } }
        }
    }

    private func receive(_ text: String?, _ isFinal: Bool, _ code: Int?, of sender: Int) {
        guard sender == round else { return }
        if let text, !text.isEmpty {
            failures = 0
            tail = text
            self.isFinal = isFinal
            onText(words)
        } else if isFinal || code != nil {
            self.isFinal = true // nothing better will come
        }
        guard code != nil || isFinal, !isSettling else { return }
        if code != nil, tail.isEmpty {
            // "Nobody spoke" is not a failure; many errors one after the other are.
            failures += 1
            guard failures < 6 else { return onFailure(ListenerFailure.notAvailable) }
        }
        startOver()
    }

    /// What was understood stays; a new request goes on from here.
    private func startOver() {
        finals = words
        tail = ""
        round += 1
        feed.use(nil)
        task?.cancel()
        listen()
    }

    private var words: String { [finals, tail].filter { !$0.isEmpty }.joined(separator: " ") }

    func settle(within limit: Duration) async -> String {
        guard !tail.isEmpty, !isFinal else { return words }
        isSettling = true
        feed.use(nil) // the end of the sound asks for the final words
        let clock = ContinuousClock(), end = clock.now + limit
        while !isFinal, clock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
        isSettling = false
        startOver()
        return finals
    }

    func forget() {
        let wasEmpty = tail.isEmpty
        finals = ""
        tail = ""
        if !wasEmpty { startOver() }
        finals = ""
    }

    func stop() {
        round += 1
        limit?.cancel()
        feed.use(nil)
        task?.cancel()
        task = nil
        recognizer = nil
    }

    /// The request that receives the sound; what arrives between two of them waits for the next.
    private final class Feed: @unchecked Sendable {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?
        private var waiting: [AVAudioPCMBuffer] = []

        func use(_ new: SFSpeechAudioBufferRecognitionRequest?) {
            lock.withLock {
                request?.endAudio()
                request = new
                guard let new else { return }
                waiting.forEach { new.append($0) }
                waiting = []
            }
        }

        func push(_ buffer: AVAudioPCMBuffer) {
            lock.withLock {
                if let request { request.append(buffer) } else { waiting = Array(waiting.suffix(60)) + [buffer] }
            }
        }
    }
}
