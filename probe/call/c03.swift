import AVFAudio
import CoreMedia
import Speech

/// On-device live transcription. Text updates arrive on the main actor.
@MainActor
final class AnalyzerListener {
    enum Failure: Error { case unavailable, notInstalled, noFormat }
    enum Engine {
        case transcriber(SpeechTranscriber)
        case dictation(DictationTranscriber)
        var module: any SpeechModule {
            switch self { case .transcriber(let m): m; case .dictation(let m): m }
        }
    }

    /// Whole text of the current utterance (final parts + live tail).
    var onText: ((String) -> Void)?
    var onFailure: ((Error) -> Void)?

    static let italian = Locale(identifier: "it-IT")
    static let vocabulary = ["Claude", "YNA Lab", "chat", "desktop", "rendering", "Blender", "PowerShell", "Spotify", "browser", "file"]

    private var analyzer: SpeechAnalyzer?
    private var feed: Feed?
    private var results: Task<Void, Never>?
    private var finals = ""
    private var tail = ""
    private var cut = CMTime.zero

    static func engine() async -> Engine? {
        let wanted = italian.identifier(.bcp47)
        if SpeechTranscriber.isAvailable {
            let locales = await SpeechTranscriber.supportedLocales
            if let l = locales.first(where: { $0.identifier(.bcp47) == wanted }) {
                return .transcriber(SpeechTranscriber(locale: l, transcriptionOptions: [],
                    reportingOptions: [.volatileResults, .fastResults], attributeOptions: []))
            }
        }
        let locales = await DictationTranscriber.supportedLocales
        if let l = locales.first(where: { $0.identifier(.bcp47) == wanted }) {
            return .dictation(DictationTranscriber(locale: l, contentHints: [.shortForm],
                transcriptionOptions: [.punctuation],
                reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: []))
        }
        return nil
    }

    /// Call from the "Chiamate" tab, long before a call. nil request = already installed.
    static func install(_ engine: Engine, progress: (Progress) -> Void) async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [engine.module]) {
            progress(request.progress)
            try await request.downloadAndInstall()
        }
    }

    func start(_ engine: Engine, natural: AVAudioFormat) async throws {
        guard await AssetInventory.status(forModules: [engine.module]) == .installed else { throw Failure.notInstalled }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [engine.module], considering: natural)
        else { throw Failure.noFormat }

        let analyzer = SpeechAnalyzer(modules: [engine.module],
                                      options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        if case .dictation = engine {
            let context = AnalysisContext()
            context.contextualStrings[.general] = Self.vocabulary
            try await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingNewest(200))
        self.analyzer = analyzer
        self.feed = Feed(format: format, continuation: continuation)

        results = Task { [weak self] in
            do {
                switch engine {
                case .transcriber(let m):
                    for try await r in m.results { self?.take(String(r.text.characters), final: r.isFinal, range: r.range) }
                case .dictation(let m):
                    for try await r in m.results { self?.take(String(r.text.characters), final: r.isFinal, range: r.range) }
                }
            } catch is CancellationError {
            } catch { self?.onFailure?(error) }
        }
        try await analyzer.start(inputSequence: stream)
    }

    /// Hand this to the engine's mic callback. Safe on the tap thread.
    var sink: ((AVAudioPCMBuffer) -> Void)? { feed.map { feed in { feed.push($0) } } }

    private func take(_ text: String, final: Bool, range: CMTimeRange) {
        guard range.end > cut else { return }          // late result of a sentence already sent
        if final { finals += text; tail = "" } else { tail = text }
        onText?((finals + tail).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The sentence is over: forget its text; the session goes on.
    func closeUtterance() {
        cut = feed?.fed ?? cut
        finals = ""; tail = ""
        Task { [analyzer] in try? await analyzer?.finalize(through: nil) }
    }

    func stop() async {
        results?.cancel(); results = nil
        feed?.finish(); feed = nil
        await analyzer?.cancelAndFinishNow()
        analyzer = nil
    }

    /// Converts and forwards in order on its own queue.
    final class Feed: @unchecked Sendable {
        private let queue = DispatchQueue(label: "call.stt.feed", qos: .userInitiated)
        private let converter: PCMConverter
        private let continuation: AsyncStream<AnalyzerInput>.Continuation
        private let lock = NSLock()
        private var frames: Int64 = 0

        init(format: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation) {
            converter = PCMConverter(output: format)
            self.continuation = continuation
        }
        var fed: CMTime {
            lock.lock(); defer { lock.unlock() }
            return CMTime(value: frames, timescale: CMTimeScale(converter.output.sampleRate))
        }
        func push(_ buffer: AVAudioPCMBuffer) {
            queue.async { [self] in
                guard let out = converter.convert(buffer) else { return }
                lock.lock(); frames += Int64(out.frameLength); lock.unlock()
                continuation.yield(AnalyzerInput(buffer: out))
            }
        }
        func finish() { queue.async { [self] in continuation.finish() } }
    }
}
