@preconcurrency import AVFAudio
import CoreMedia
import Speech

/// The recognizer of iOS 26: on the phone, without the one-minute limit of the older one.
@MainActor
final class AnalyzerListener: Listener {
    enum Engine {
        /// Better with conversation, but it takes no hints.
        case transcriber
        /// Made for short dictated sentences; it knows the names we tell it.
        case dictation
    }

    private enum Module {
        case transcriber(SpeechTranscriber)
        case dictation(DictationTranscriber)

        var speech: any SpeechModule {
            switch self {
            case .transcriber(let module): module
            case .dictation(let module): module
            }
        }
    }

    var onText: (String) -> Void = { _ in }
    var onFailure: (Error) -> Void = { _ in }
    let sink: @Sendable (AVAudioPCMBuffer) -> Void

    private static let italian = Locale(identifier: "it-IT").identifier(.bcp47)
    private static var isInstalling = false

    private let engine: Engine
    private let feed: Feed
    private var analyzer: SpeechAnalyzer?
    private var results: Task<Void, Never>?
    /// The words that will not change any more, and the ones that still may.
    private var finals = ""
    private var tail = ""
    /// Everything before this point belongs to sentences already taken.
    private var cut = CMTime.zero

    init(_ engine: Engine) {
        self.engine = engine
        let feed = Feed()
        self.feed = feed
        sink = { feed.push($0) }
    }

    func start() async throws {
        guard let module = await module() else { throw ListenerFailure.notAvailable }
        guard await AssetInventory.status(forModules: [module.speech]) == .installed else {
            Self.install(module)
            throw ListenerFailure.notInstalled
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module.speech]) else { throw ListenerFailure.notAvailable }
        let analyzer = SpeechAnalyzer(modules: [module.speech], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        if case .dictation = module {
            let context = AnalysisContext()
            context.contextualStrings[.general] = HeardText.hints
            try await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingNewest(400))
        self.analyzer = analyzer
        results = Task { [weak self] in
            do {
                switch module {
                case .transcriber(let module):
                    for try await r in module.results { self?.take(String(r.text.characters), isFinal: r.isFinal, range: r.range) }
                case .dictation(let module):
                    for try await r in module.results { self?.take(String(r.text.characters), isFinal: r.isFinal, range: r.range) }
                }
            } catch is CancellationError {
            } catch {
                self?.onFailure(error)
            }
        }
        try await analyzer.start(inputSequence: stream)
        feed.open(format: format, continuation)
    }

    private func module() async -> Module? {
        switch engine {
        case .transcriber:
            guard SpeechTranscriber.isAvailable else { return nil }
            let locales = await SpeechTranscriber.supportedLocales
            guard let locale = locales.first(where: { $0.identifier(.bcp47) == Self.italian }) else { return nil }
            return .transcriber(SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: []))
        case .dictation:
            let locales = await DictationTranscriber.supportedLocales
            guard let locale = locales.first(where: { $0.identifier(.bcp47) == Self.italian }) else { return nil }
            return .dictation(DictationTranscriber(locale: locale, contentHints: [.shortForm], transcriptionOptions: [.punctuation],
                                                   reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: []))
        }
    }

    /// iOS downloads the model for Italian once, in the background; until then the older recognizer listens.
    private static func install(_ module: Module) {
        guard !isInstalling else { return }
        isInstalling = true
        Task {
            defer { isInstalling = false }
            do {
                try await AssetInventory.assetInstallationRequest(supporting: [module.speech])?.downloadAndInstall()
                PhoneLog.info(.call, "Italian model installed")
            } catch {
                PhoneLog.warning(.call, "Italian model not installed", ["code": String((error as NSError).code)])
            }
        }
    }

    private func take(_ text: String, isFinal: Bool, range: CMTimeRange) {
        guard range.end > cut else { return } // the late result of a sentence already taken
        if isFinal {
            finals += text
            tail = ""
        } else {
            tail = text
        }
        onText(words)
    }

    func settle(within limit: Duration) async -> String {
        guard !tail.isEmpty, let analyzer else { return words }
        Task { try? await analyzer.finalize(through: nil) }
        let clock = ContinuousClock(), end = clock.now + limit
        // The final result may never come: the live words are good too.
        while !tail.isEmpty, clock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
        return words
    }

    private var words: String { (finals + tail).trimmingCharacters(in: .whitespacesAndNewlines) }

    func forget() {
        cut = feed.end
        finals = ""
        tail = ""
    }

    func stop() {
        results?.cancel()
        results = nil
        feed.close()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
    }

    /// Converts the microphone's sound and hands it on, in order, on its own queue.
    private final class Feed: @unchecked Sendable {
        private let queue = DispatchQueue(label: "speech.feed", qos: .userInitiated)
        private let lock = NSLock()
        private var converter: PCMConverter?
        private var continuation: AsyncStream<AnalyzerInput>.Continuation?
        private var frames: Int64 = 0

        /// How much sound was given so far.
        var end: CMTime {
            lock.withLock { CMTime(value: frames, timescale: CMTimeScale(converter?.output.sampleRate ?? 16_000)) }
        }

        func open(format: AVAudioFormat, _ continuation: AsyncStream<AnalyzerInput>.Continuation) {
            lock.withLock {
                converter = PCMConverter(output: format)
                self.continuation = continuation
            }
        }

        func push(_ buffer: AVAudioPCMBuffer) {
            queue.async { [self] in
                let (converter, continuation) = lock.withLock { (self.converter, self.continuation) }
                guard let converter, let continuation, let sound = converter.convert(buffer) else { return }
                lock.withLock { self.frames += Int64(sound.frameLength) }
                continuation.yield(AnalyzerInput(buffer: sound))
            }
        }

        func close() {
            lock.withLock {
                continuation?.finish()
                continuation = nil
            }
        }
    }
}
