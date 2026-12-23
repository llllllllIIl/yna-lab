import Foundation

/// The first message of /ws/audio, sent again when the PC changes output (docs/api.md, "Audio streaming").
struct SoundFormat: Decodable, Equatable, Sendable {
    enum Codec: String, Decodable, Sendable { case pcm16, aac }

    let codec: Codec
    let sampleRate: Double
    let channels: Int
    let framesPerPacket: Int
}

/// One binary message of /ws/audio.
struct SoundPacket: Equatable, Sendable {
    /// Something was lost before this one.
    let hasGap: Bool
    /// The PC is quiet: no samples, only a sign of life.
    let isSilence: Bool
    let frames: Int
    let number: UInt32
    let samples: Data

    init?(_ data: Data) {
        guard data.count >= 16, data[data.startIndex] == 1 else { return nil }
        func value(_ at: Int, _ size: Int) -> UInt32 {
            (0..<size).reduce(0) { $0 | UInt32(data[data.startIndex + at + $1]) << (8 * UInt32($1)) }
        }
        let flags = value(1, 1)
        hasGap = flags & 1 != 0
        isSilence = flags & 2 != 0
        frames = Int(value(2, 2))
        number = value(4, 4)
        samples = isSilence ? Data() : data.dropFirst(16)
        if !isSilence, samples.isEmpty { return nil }
    }
}

/// How much sound to keep ready before playing: little, so that the music follows the PC, and more only
/// when the network makes it run out.
struct JitterPolicy: Equatable, Sendable {
    /// Seconds.
    private(set) var target: Double
    private let least: Double
    private var calmSince: TimeInterval

    static let most = 0.6

    init(isHome: Bool, now: TimeInterval) {
        least = isHome ? 0.12 : 0.35
        target = least
        calmSince = now
    }

    mutating func ranOut(now: TimeInterval) {
        target = min(Self.most, target + 0.04)
        calmSince = now
    }

    /// After two quiet minutes it dares a little less.
    mutating func packet(now: TimeInterval) {
        guard now - calmSince > 120, target > least else { return }
        target = max(least, target - 0.02)
        calmSince = now
    }
}

/// When to try again after the sound stopped arriving.
struct Backoff: Equatable, Sendable {
    private(set) var failures = 0
    private static let steps = [0.5, 1, 2, 4, 8, 15]

    /// `chance`: 0…1, so that many phones do not come back all together.
    mutating func next(chance: Double = .random(in: 0...1)) -> TimeInterval {
        let step = Self.steps[min(failures, Self.steps.count - 1)]
        failures += 1
        return step * (0.8 + 0.4 * chance)
    }

    mutating func worked() { failures = 0 }
}
