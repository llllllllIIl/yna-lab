@preconcurrency import AVFAudio

/// How loud the voice is, every 10 ms, addressed by the player's position. A tap would tell it about ten times a second,
/// too few for lips; the samples are already here before they are heard.
final class MouthTrack: @unchecked Sendable {
    /// 10 ms at 48 kHz, the format of the voice.
    static let hop = 480
    private let lock = NSLock()
    private var segments: [(start: Int64, values: [Float])] = []
    private var end: Int64 = 0

    func reset() {
        lock.withLock {
            segments = []
            end = 0
        }
    }

    /// `now`: where the player is. After a silence a buffer starts there, not where the last one ended.
    func append(_ buffer: AVAudioPCMBuffer, now: Int64?) {
        guard let samples = buffer.floatChannelData?[0] else { return }
        append(Self.loudness(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength))), count: Int64(buffer.frameLength), now: now)
    }

    func append(_ values: [Float], count: Int64, now: Int64?) {
        lock.withLock {
            let start = max(end, now ?? 0)
            segments.append((start, values))
            end = start + count
            segments.removeAll { $0.start + Int64($0.values.count * Self.hop) < (now ?? 0) - 48_000 }
        }
    }

    func level(at sample: Int64) -> Double {
        lock.withLock {
            guard let segment = segments.last(where: { $0.start <= sample }) else { return 0 }
            let index = Int(sample - segment.start) / Self.hop
            return index < segment.values.count ? Double(segment.values[index]) : 0
        }
    }

    /// 0…1 for every 10 ms, from about -46 to -14 dBFS.
    static func loudness(_ samples: UnsafeBufferPointer<Float>) -> [Float] {
        var values: [Float] = []
        values.reserveCapacity(samples.count / hop + 1)
        for start in stride(from: 0, to: samples.count, by: hop) {
            let stop = min(samples.count, start + hop)
            values.append(opening(Loudness.decibels(samples, start..<stop)))
        }
        return values
    }

    static func opening(_ decibels: Float) -> Float {
        pow(min(1, max(0, (decibels + 46) / 32)), 0.8)
    }
}

enum Loudness {
    static func decibels(_ samples: UnsafeBufferPointer<Float>, _ range: Range<Int>) -> Float {
        guard !range.isEmpty else { return -90 }
        var sum: Float = 0
        for i in range { sum += samples[i] * samples[i] }
        return max(-90, 10 * log10(sum / Float(range.count) + 1e-9))
    }
}
