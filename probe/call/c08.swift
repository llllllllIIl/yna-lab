import AVFAudio

/// Loudness of everything queued, every 10 ms, addressed by player sample position.
final class MouthTrack: @unchecked Sendable {
    private let lock = NSLock()
    private let hop = 480                                      // 10 ms at 48 kHz
    private var segments: [(start: Int64, values: [Float])] = []
    private var end: Int64 = 0

    func reset() { lock.lock(); segments = []; end = 0; lock.unlock() }

    func append(_ b: AVAudioPCMBuffer, now: Int64?) {
        guard let p = b.floatChannelData?[0] else { return }
        let n = Int(b.frameLength)
        var values: [Float] = []
        values.reserveCapacity(n / hop + 1)
        for i in stride(from: 0, to: n, by: hop) {
            var sum: Float = 0
            let last = min(n, i + hop)
            for j in i..<last { sum += p[j] * p[j] }
            let db = 10 * log10(sum / Float(last - i) + 1e-9)
            values.append(pow(min(1, max(0, (db + 46) / 32)), 0.8))
        }
        lock.lock(); defer { lock.unlock() }
        let start = max(end, now ?? 0)                         // after a gap a buffer starts "now"
        segments.append((start, values))
        end = start + Int64(n)
        segments.removeAll { $0.start + Int64($0.values.count * hop) < (now ?? 0) - 48_000 }
    }

    func level(at sample: Int64) -> Float {
        lock.lock(); defer { lock.unlock() }
        guard let s = segments.last(where: { $0.start <= sample }) else { return 0 }
        let i = Int(sample - s.start) / hop
        return i < s.values.count ? s.values[i] : 0
    }
}
