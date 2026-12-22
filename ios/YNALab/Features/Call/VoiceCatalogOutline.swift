import AVFoundation
import Observation

// Outlines of what module voice brings, with the same names: this file is deleted when it is merged.

extension CallCenter {
    var camera: AVCaptureSession? { nil }
}

/// The voices Claude can speak with.
@MainActor
@Observable
final class VoiceCatalog {
    struct Voice: Identifiable, Hashable {
        enum Quality: Int { case basic, good, best }
        let id: String
        let name: String
        let detail: String
        let isOnPC: Bool
        let isInstalled: Bool
        let quality: Quality
    }

    static let speeds = 0.8...1.3
    static let betterVoicesPath = "Impostazioni, Accessibilità, Leggi e parla, Voci, Italiano"

    var voices: [Voice] { pcVoices + phoneVoices }
    private(set) var pcVoices: [Voice] = []
    private(set) var phoneVoices = [Voice(id: "alice", name: "Alice", detail: "Voce semplice dell'iPhone", isOnPC: false, isInstalled: true, quality: .basic)]
    private(set) var chosen = "alice"
    var speed = 1.0
    private(set) var install: VoicePack.Install?
    private(set) var playing: String?
    private(set) var isLoadingSample = false
    var hasOnlyBasicVoices: Bool { !phoneVoices.contains { $0.quality != .basic } }

    @ObservationIgnored private let connection: Connection

    init(connection: Connection, events: EventStream, sound: AudioSessionOwner, banners: Banners) {
        self.connection = connection
        connection.onChange { [weak self] in if $0 == .online { self?.refresh() } }
        events.onEvent { [weak self] event in if case .voices(let install) = event { self?.install = install; self?.refresh() } }
    }

    func choose(_ voice: Voice) { chosen = voice.id }

    func refresh() {
        Task {
            guard let pack = try? await connection.client.voices() else { return }
            install = pack.install
            pcVoices = pack.voices.map { Voice(id: "pc/\($0.id)", name: $0.name, detail: $0.description, isOnPC: true, isInstalled: $0.installed, quality: .best) }
            if install?.state == .installed, chosen == "alice", LaunchOptions.demo { chosen = pcVoices.first?.id ?? chosen }
        }
    }

    func downloadPack() { Task { try? await connection.client.installVoices(); refresh() } }
    func removePack() { Task { try? await connection.client.removeVoices(); refresh() } }
    func level() -> Double { playing == nil ? 0 : CallSamples.murmur(at: Date().timeIntervalSinceReferenceDate) }
    func play(_ voice: Voice) { playing = voice.id }
    func stop() { playing = nil }
}
