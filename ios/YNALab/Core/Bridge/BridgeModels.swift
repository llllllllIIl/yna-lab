import Foundation

// Shapes of the bridge's answers, as documented in docs/api.md.

struct HealthInfo: Codable, Equatable {
    let name: String
    let version: String
    let hostname: String?
}

struct PCStatus: Codable, Equatable {
    let hostname: String
    let cpu: Double
    let ram: Double
    let gpu: Double?
    let streaming: Bool
    let shutdownAt: String?
}

struct MediaState: Codable, Equatable {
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
}

struct VolumeInfo: Codable, Equatable { let percent: Int }

struct BridgeSettings: Codable, Equatable { let adMute: Bool }

struct EqInfo: Codable, Equatable {
    var gainsDb: [Float]
    var preset: String
    var bands: [Float]?
    var presets: [String]?
}

struct ScreenInfo: Codable, Equatable, Identifiable {
    let index: Int
    let name: String
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    let primary: Bool
    var id: Int { index }
}

struct SessionSummary: Codable, Equatable, Identifiable {
    let id: String
    let cwd: String
    let title: String
    let updatedAt: String
    let messageCount: Int
}

enum MediaCommand: String, CaseIterable {
    case play, pause, toggle, next, previous, shuffle, `repeat`
}

enum PCAction: Equatable {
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
    case offline
    case unauthorized
    case server(Int)
    case badCode(String)
}
