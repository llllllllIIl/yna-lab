import Foundation

// Shapes of the bridge's answers, as documented in docs/api.md.

enum BridgeJSON {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

struct HealthInfo: Codable, Equatable, Sendable {
    let name: String
    let version: String
    let hostname: String?
    /// Missing in version 1 of the PC program.
    let id: String?
    let api: Int?

    static let neededApi = 2
    var isUpToDate: Bool { (api ?? 1) >= Self.neededApi }
}

struct PairingAnswer: Codable, Equatable, Sendable {
    let token: String
    let id: String?
    let name: String?
}

struct NetworkInfo: Codable, Equatable, Sendable {
    struct Address: Codable, Equatable, Sendable {
        let host: String
        let kind: PCAddress.Kind
    }
    let id: String
    let name: String
    let port: Int
    let addresses: [Address]

    var pcAddresses: [PCAddress] {
        addresses.compactMap { a in
            HostAddress.parse(a.host.contains(":") ? "[\(a.host)]:\(port)" : "\(a.host):\(port)").map { PCAddress(address: $0, kind: a.kind) }
        }
    }
}

struct PCStatus: Codable, Equatable, Sendable {
    let hostname: String
    let cpu: Double
    let ram: Double
    let gpu: Double?
    let streaming: Bool
    let shutdownAt: String?

    /// The bridge writes this time with seven decimals and the PC's own offset.
    var shutdownDate: Date? {
        guard let shutdownAt else { return nil }
        return (try? Date(shutdownAt, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(shutdownAt, strategy: .iso8601))
    }
}

struct MediaState: Codable, Equatable, Sendable {
    var title: String?
    var artist: String?
    var album: String?
    var durationMs: Int64
    var positionMs: Int64
    var isPlaying: Bool
    var shuffle: Bool
    var `repeat`: String
    var sourceApp: String?
    var hasArtwork: Bool
    var isAd: Bool
    var artworkId: String?
    var canSeek: Bool?
    var canNext: Bool?
    var canPrevious: Bool?
    var canShuffle: Bool?
    var canRepeat: Bool?
}

struct VolumeInfo: Codable, Equatable, Sendable { let percent: Int }

struct BridgeSettings: Codable, Equatable, Sendable { let adMute: Bool }

struct EqInfo: Codable, Equatable, Sendable {
    var gainsDb: [Float]
    var preset: String
    var bands: [Float]?
    var presets: [String]?
}

struct ScreenInfo: Codable, Equatable, Identifiable, Sendable {
    let index: Int
    let name: String
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    let primary: Bool
    var id: Int { index }
}

struct VoicePack: Codable, Equatable, Sendable {
    enum InstallState: String, Codable, Sendable { case missing, downloading, installed, failed }
    struct Install: Codable, Equatable, Sendable {
        let state: InstallState
        let done: Int
        let total: Int
        let error: String?
        var progress: Double { total > 0 ? Double(done) / Double(total) : 0 }
    }
    struct Voice: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let name: String
        let description: String
        let installed: Bool
        let sizeMb: Int
    }
    let install: Install
    let voices: [Voice]
}

enum MediaCommand: String, CaseIterable, Sendable {
    case play, pause, toggle, next, previous, shuffle, `repeat`
}

enum PCAction: Equatable, Sendable {
    case lock, sleep, cancelShutdown
    case shutdown(minutes: Int)

    var path: String {
        switch self {
        case .lock: "/actions/lock"
        case .sleep: "/actions/sleep"
        case .cancelShutdown: "/actions/cancel-shutdown"
        case .shutdown: "/actions/shutdown"
        }
    }
}

enum BridgeError: Error, Equatable {
    /// Nobody answered.
    case offline
    /// iOS does not let the app use the local network.
    case localNetworkDenied
    /// The PC does not know this phone any more.
    case unauthorized
    /// The six digits of the pairing are not the ones on the PC.
    case wrongCode
    /// Not possible, with a sentence for the user.
    case refused(String)
    case server(Int)
    case badAnswer

    var message: String {
        switch self {
        case .offline: "Il PC non risponde."
        case .localNetworkDenied: "Consenti a YNA Lab di usare la rete locale: Impostazioni, App, YNA Lab."
        case .unauthorized: "Il PC non riconosce più questo telefono."
        case .wrongCode: "Codice sbagliato, ricontrolla le 6 cifre sotto il QR."
        case .refused(let text): text
        case .server, .badAnswer: "Il programma sul PC ha avuto un problema."
        }
    }
}
