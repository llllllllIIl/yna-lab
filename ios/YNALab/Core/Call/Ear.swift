@preconcurrency import AVFAudio
import Foundation

/// Between the microphone and the recognizer: it measures the voice, keeps the last instants, and lets the sound through only
/// when somebody should be heard.
final class Ear: @unchecked Sendable {
    /// The user talks over Claude. On the main queue.
    var onTalksOver: (@MainActor @Sendable () -> Void)?
    /// The user's voice is there now, a few times a second. On the main queue.
    var onVoice: (@MainActor @Sendable () -> Void)?

    private let queue = DispatchQueue(label: "call.ear", qos: .userInitiated)
    private let lock = NSLock()
    private var loudness = 0.0
    private var mode = CallMachine.Ear.closed
    private var gate = VoiceGate()
    private var sink: (@Sendable (AVAudioPCMBuffer) -> Void)?
    /// The last instants: the first syllable was said before we knew that it was a voice.
    private var recent: [AVAudioPCMBuffer] = []
    private var lastNews = Date.distantPast

    /// 0…1, how loud the user is now.
    var level: Double { lock.withLock { loudness } }

    func connect(_ sink: (@Sendable (AVAudioPCMBuffer) -> Void)?) { queue.async { self.sink = sink } }

    func listen(_ new: CallMachine.Ear) {
        queue.async { [self] in
            guard new != mode else { return }
            if mode == .overClaude, new == .open {
                // Somebody who talked over Claude needs all of it, who answers at once the last instant.
                give(seconds: gate.isTalking ? 0.8 : 0.3)
            }
            if new == .closed { lock.withLock { self.loudness = 0 } }
            mode = new
            recent = []
        }
    }

    /// Claude was stopped for a noise.
    func wasWrong() { queue.async { self.gate.wasWrong() } }

    /// From the microphone's thread, with a buffer of our own.
    func hear(_ buffer: AVAudioPCMBuffer) {
        queue.async { [self] in
            guard mode != .closed else { return }
            let wasTalking = gate.isTalking
            measure(buffer)
            if mode == .open {
                sink?(buffer)
                if gate.isLoud, Date().timeIntervalSince(lastNews) > 0.1 {
                    lastNews = Date()
                    tell(onVoice)
                }
            } else {
                recent.append(buffer)
                while recent.count > 1, recent.dropFirst().reduce(0, { $0 + $1.seconds }) > 0.8 { recent.removeFirst() }
                if gate.isTalking, !wasTalking { tell(onTalksOver) }
            }
        }
    }

    private func give(seconds: Double) {
        var left = seconds
        let chosen = recent.reversed().prefix { buffer in
            defer { left -= buffer.seconds }
            return left > 0
        }
        chosen.reversed().forEach { sink?($0) }
    }

    private func measure(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0] else { return }
        let all = UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength))
        let slice = max(1, Int(buffer.format.sampleRate / 100))
        var top: Float = -90
        for start in stride(from: 0, to: all.count, by: slice) {
            let decibels = Loudness.decibels(all, start..<min(all.count, start + slice))
            gate.hear(decibels, overClaude: mode == .overClaude)
            top = max(top, decibels)
        }
        let value = mode == .open ? Double(min(1, max(0, (top + 52) / 34))) : 0
        lock.withLock { loudness = value }
    }

    private func tell(_ handler: (@MainActor @Sendable () -> Void)?) {
        guard let handler else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { handler() } }
    }
}
