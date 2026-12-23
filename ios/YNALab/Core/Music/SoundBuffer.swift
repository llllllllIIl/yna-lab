import Foundation
import Synchronization

/// Between the network and the loudspeaker: one side writes the packets, the other reads whenever the hardware asks.
/// It never blocks and never allocates while playing. The clocks of the PC and of the phone differ a little:
/// it reads a hair faster or slower to stay at the wanted length, and every start, stop or jump fades.
final class SoundBuffer: @unchecked Sendable {
    static let capacity = 1 << 18
    private static let mask = capacity - 1
    /// Frames of a fade: 5 ms.
    private static let fade = 220.0

    /// Left and right one after the other.
    private let samples: UnsafeMutablePointer<Float>
    private let written = Atomic<Int>(0)
    /// First frame that the reader still needs.
    private let taken = Atomic<Int>(0)
    private let wanted = Atomic<Int>(5292)
    private let isRunning = Atomic<Bool>(false)
    /// Everything before this frame belongs to a stream that ended.
    private let floor = Atomic<Int>(0)
    private let emptied = Atomic<Int>(0)

    // Only the reader touches these.
    private var place = 0.0
    private var gain = 0.0
    private var level = 0.0
    private var isPlaying = false
    private var jumps = false

    // Only the writer touches these.
    private var last: (Float, Float) = (0, 0)

    init() {
        samples = .allocate(capacity: Self.capacity * 2)
        samples.initialize(repeating: 0, count: Self.capacity * 2)
    }

    deinit { samples.deallocate() }

    /// Frames waiting to be played.
    var length: Int { written.load(ordering: .acquiring) - taken.load(ordering: .acquiring) }
    /// It has enough and is playing; false: it collects.
    var plays: Bool { isRunning.load(ordering: .acquiring) }
    /// How many times it ran out while playing.
    var timesEmpty: Int { emptied.load(ordering: .acquiring) }
    /// Frames to keep ready.
    func setTarget(_ frames: Int) { wanted.store(min(Self.capacity / 2, max(1, frames)), ordering: .releasing) }

    // MARK: Writing

    /// Interleaved stereo. `isJoint`: what came before is missing, soften the step.
    func write(_ frames: Int, isJoint: Bool, _ sample: (Int) -> (Float, Float)) {
        let start = written.load(ordering: .relaxed)
        // The reader has stopped: the newest sound does not fit.
        guard frames > 0, start + frames - taken.load(ordering: .acquiring) < Self.capacity else { return }
        let first = sample(0)
        let step = isJoint ? (last.0 - first.0, last.1 - first.1) : (0, 0)
        for i in 0..<frames {
            var (left, right) = sample(i)
            if isJoint, i < 256 {
                let rest = 1 - Float(i) / 256
                left += step.0 * rest
                right += step.1 * rest
            }
            let at = (start + i) & Self.mask
            samples[2 * at] = left
            samples[2 * at + 1] = right
            last = (left, right)
        }
        written.store(start + frames, ordering: .releasing)
    }

    /// Another stream begins: what is left must not be heard.
    func clear() {
        floor.store(written.load(ordering: .relaxed), ordering: .releasing)
        last = (0, 0)
    }

    // MARK: Reading

    /// Called by the audio thread.
    func read(_ frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        let end = written.load(ordering: .acquiring), target = Double(wanted.load(ordering: .acquiring))
        let first = Double(floor.load(ordering: .acquiring))
        if place < first {
            place = first
            isPlaying = false
            jumps = false
            gain = 0
        }
        var available = Double(end) - place
        if !isPlaying, available >= target {
            // It may have collected too much while it waited.
            place = Double(end) - target
            available = target
            level = target
            isPlaying = true
        }
        guard isPlaying else {
            for i in 0..<frames { (left[i], right[i]) = (0, 0) }
            return publish()
        }
        // About two seconds of memory: single packets do not count.
        level += (available - level) * min(1, Double(frames) / 88200)
        if available > target + 11025 { jumps = true }
        let speed = 1 + min(0.004, max(-0.004, (level - target) / 441_000))
        for i in 0..<frames {
            let rest = Double(end) - place
            if rest < 2 {
                // Nothing more: what remains of the block is silence, and it collects again.
                for j in i..<frames { (left[j], right[j]) = (0, 0) }
                isPlaying = false
                jumps = false
                gain = 0
                emptied.add(1, ordering: .releasing)
                break
            }
            let isLeaving = jumps || rest < Self.fade + 2
            gain = isLeaving ? max(0, gain - 1 / Self.fade) : min(1, gain + 1 / Self.fade)
            if jumps, gain == 0 {
                place = Double(end) - target
                level = target
                jumps = false
            }
            let index = Int(place), part = Float(place - Double(index)), volume = Float(gain)
            let a = index & Self.mask, b = (index + 1) & Self.mask
            left[i] = (samples[2 * a] + (samples[2 * b] - samples[2 * a]) * part) * volume
            right[i] = (samples[2 * a + 1] + (samples[2 * b + 1] - samples[2 * a + 1]) * part) * volume
            place += speed
        }
        publish()
    }

    private func publish() {
        taken.store(Int(place), ordering: .releasing)
        isRunning.store(isPlaying, ordering: .releasing)
    }
}
