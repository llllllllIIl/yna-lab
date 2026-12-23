@preconcurrency import AVFAudio
import Foundation
import Observation

/// The voices Claude can speak with, the PC's and the iPhone's, and the one the user chose.
@MainActor
@Observable
final class VoiceCatalog {
    struct Voice: Identifiable, Hashable {
        enum Quality: Int, Comparable {
            case basic, good, best
            static func < (a: Quality, b: Quality) -> Bool { a.rawValue < b.rawValue }
        }

        let id: String
        let name: String
        /// "Calma e chiara", "Qualità migliore".
        let detail: String
        let isOnPC: Bool
        /// A voice of the PC can be used only after the download of the pack.
        let isInstalled: Bool
        let quality: Quality
    }

    static let speeds = 0.8...1.3

    /// The PC's first, then the iPhone's, best first.
    var voices: [Voice] { pcVoices + phoneVoices }
    private(set) var pcVoices: [Voice] = []
    private(set) var phoneVoices: [Voice] = []
    /// `id` of the voice in use.
    private(set) var chosen = ""
    /// 1 is the voice's own speed.
    var speed: Double {
        get { savedSpeed }
        set {
            savedSpeed = min(Self.speeds.upperBound, max(Self.speeds.lowerBound, newValue))
            defaults.set(savedSpeed, forKey: Key.speed)
            player?.setSpeed(savedSpeed)
        }
    }
    private var savedSpeed: Double
    /// The download of the PC's voices; nil until the PC has told it.
    private(set) var install: VoicePack.Install?
    /// `id` of the voice whose sample is being heard, and whether it is still on its way.
    private(set) var playing: String?
    private(set) var isLoadingSample = false

    /// The iPhone has only its small voices: better ones are free, but only the user can download them.
    var hasOnlyBasicVoices: Bool { !phoneVoices.contains { $0.quality > .basic } }
    static let betterVoicesPath = "Impostazioni, Accessibilità, Leggi e parla, Voci, Italiano"

    private enum Key { static let voice = "claudeVoice", speed = "claudeVoiceSpeed" }
    private static let sentence = "Ciao, sono Claude. Quando mi chiami ti rispondo con questa voce."

    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private let sound: AudioSessionOwner
    @ObservationIgnored private let banners: Banners
    @ObservationIgnored private let defaults: UserDefaults
    /// Asked here: when the download ends Claude starts using it.
    @ObservationIgnored private var isAwaitingPack = false
    @ObservationIgnored private var player: (any VoiceOutput)?
    @ObservationIgnored private var engine: VoiceEngine?
    @ObservationIgnored private var maker: (any SpeechMaker)?
    @ObservationIgnored private var lease: AudioSessionOwner.Lease?
    @ObservationIgnored private var sample: Task<Void, Never>?

    init(connection: Connection, events: EventStream, sound: AudioSessionOwner, banners: Banners, defaults: UserDefaults = .standard) {
        self.connection = connection
        self.sound = sound
        self.banners = banners
        self.defaults = defaults
        let saved = defaults.double(forKey: Key.speed)
        savedSpeed = Self.speeds.contains(saved) ? saved : 1
        findPhoneVoices()
        connection.onChange { [weak self] in if $0 == .online { self?.refresh() } }
        events.onEvent { [weak self] event in
            if case .voices(let install) = event { self?.receive(install) }
        }
    }

    /// The PC's voice for a call, nil when the iPhone speaks.
    var pcVoice: String? { chosen.hasPrefix("pc/") ? Self.pcID(chosen) : nil }

    /// The iPhone's voice to use, also when the PC's is late.
    var phoneVoice: String? { phoneVoices.contains { $0.id == chosen } ? chosen : phoneVoices.first?.id }

    func choose(_ voice: Voice) {
        guard voice.isInstalled else { return }
        chosen = voice.id
        defaults.set(voice.id, forKey: Key.voice)
    }

    // MARK: The list

    /// When the page opens: voices downloaded in the settings of iOS appear without starting the app again.
    func refresh() {
        findPhoneVoices()
        Task {
            guard let pack = try? await connection.client.voices() else { return }
            show(pack)
        }
    }

    func show(_ pack: VoicePack) {
        install = pack.install
        pcVoices = pack.voices.map {
            Voice(id: "pc/\($0.id)", name: $0.name, detail: $0.description, isOnPC: true, isInstalled: $0.installed, quality: .best)
        }
        choosePackIfAwaited()
        settleChoice()
    }

    private func receive(_ install: VoicePack.Install) {
        let was = self.install?.state
        self.install = install
        if install.state != was, install.state == .installed || install.state == .missing { refresh() }
        if install.state == .failed, isAwaitingPack {
            isAwaitingPack = false
            banners.problem("Voce non scaricata", install.error ?? "Riprova tra poco.")
        }
    }

    private func findPhoneVoices() {
        phoneVoices = Self.installedOnPhone()
        settleChoice()
    }

    private static func installedOnPhone() -> [Voice] {
        if LaunchOptions.demo {
            return [Voice(id: "demo.federica", name: "Federica", detail: detail(.best), isOnPC: false, isInstalled: true, quality: .best),
                    Voice(id: "demo.alice", name: "Alice", detail: detail(.good), isOnPC: false, isInstalled: true, quality: .good)]
        }
        return PhoneVoice.italian.map { voice in
            let quality: Voice.Quality = switch voice.quality {
            case .premium: .best
            case .enhanced: .good
            default: .basic
            }
            return Voice(id: voice.identifier, name: plainName(voice.name), detail: detail(quality), isOnPC: false, isInstalled: true, quality: quality)
        }
    }

    private static func detail(_ quality: Voice.Quality) -> String {
        switch quality {
        case .best: "La più naturale dell'iPhone"
        case .good: "Voce migliorata dell'iPhone"
        case .basic: "Voce semplice dell'iPhone"
        }
    }

    /// "Alice (Enhanced)" is "Alice".
    nonisolated static func plainName(_ name: String) -> String {
        name.replacingOccurrences(of: "\\s*\\(.*\\)", with: "", options: .regularExpression)
    }

    /// A choice made before stays also while its voice cannot be seen; without one, the best voice of the iPhone.
    private func settleChoice() {
        let saved = defaults.string(forKey: Key.voice) ?? ""
        let isUsable = voices.contains { $0.id == saved && $0.isInstalled } || saved.hasPrefix("pc/") && install == nil
        chosen = isUsable ? saved : phoneVoices.first?.id ?? ""
    }

    private static func pcID(_ id: String) -> String { String(id.dropFirst("pc/".count)) }

    // MARK: The PC's pack

    func downloadPack() {
        isAwaitingPack = true
        Task {
            do {
                try await connection.client.installVoices()
                refresh()
            } catch {
                isAwaitingPack = false
                banners.problem(error)
            }
        }
    }

    func removePack() {
        stop()
        Task {
            do {
                try await connection.client.removeVoices()
                refresh()
            } catch { banners.problem(error) }
        }
    }

    private func choosePackIfAwaited() {
        guard isAwaitingPack, install?.state == .installed, let first = pcVoices.first(where: \.isInstalled) else { return }
        isAwaitingPack = false
        choose(first)
        banners.show("La voce naturale è pronta", "Da ora Claude ti parla con \(first.name).")
    }

    // MARK: Samples

    /// How loud the sample is now, for a face that speaks with it.
    func level() -> Double { playing == nil ? 0 : player?.mouthLevel() ?? 0 }

    func play(_ voice: Voice) {
        stop()
        playing = voice.id
        isLoadingSample = true
        sample = Task {
            do {
                let output = try await openPlayer()
                if voice.isOnPC {
                    let data = try await connection.client.voiceSample(Self.pcID(voice.id))
                    guard let buffer = try await Self.decode(data) else { throw BridgeError.badAnswer }
                    guard !Task.isCancelled else { return }
                    finishSample(of: output, with: [buffer])
                } else {
                    let maker = PhoneSpeech.maker(voice.id)
                    self.maker = maker
                    var pieces: [AVAudioPCMBuffer] = []
                    maker.make(Self.sentence) { [weak self] piece in
                        guard let self, playing == voice.id else { return }
                        if let piece { pieces.append(piece) } else { finishSample(of: output, with: pieces) }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                stop()
                banners.problem(error)
            }
        }
    }

    func stop() {
        sample?.cancel()
        sample = nil
        maker?.cancel()
        maker = nil
        playing = nil
        isLoadingSample = false
        player?.flush()
        player = nil
        guard let old = engine else { return closeSound() }
        engine = nil
        Task {
            await old.stop()
            if playing == nil { closeSound() }
        }
    }

    private func closeSound() {
        sound.release(lease)
        lease = nil
    }

    private func openPlayer() async throws -> any VoiceOutput {
        if lease == nil {
            lease = try sound.take(.preview) { [weak self] paused in if paused { self?.stop() } }
        }
        #if targetEnvironment(simulator)
        let output = ClockOutput()
        #else
        let output = VoiceEngine([])
        engine = output
        try await output.start()
        #endif
        output.setSpeed(speed)
        player = output
        return output
    }

    private func finishSample(of output: any VoiceOutput, with pieces: [AVAudioPCMBuffer]) {
        isLoadingSample = false
        guard !pieces.isEmpty else { return stop() }
        let over: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in if self?.player === output { self?.stop() } }
        }
        for (index, piece) in pieces.enumerated() {
            output.enqueue(piece, movesMouth: true, played: index == pieces.count - 1 ? over : nil)
        }
    }

    private nonisolated static func decode(_ wav: Data) async throws -> AVAudioPCMBuffer? {
        let file = URL.temporaryDirectory.appending(path: "voce-\(UUID().uuidString).wav")
        try wav.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try AVAudioPCMBuffer.sound(file: file).flatMap { PCMConverter(output: VoiceFormat.output).convert($0) }
    }
}
