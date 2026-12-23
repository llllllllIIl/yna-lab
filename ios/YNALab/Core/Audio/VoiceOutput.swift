@preconcurrency import AVFAudio

/// Where Claude's voice comes out. It says how far it is, so that words on the screen and the mouth follow what is heard.
protocol VoiceOutput: AnyObject, Sendable {
    /// Seconds of voice played since the start or the last `flush`.
    var position: Double { get }
    /// `buffer` in `VoiceFormat.output`. `played`: it was really heard; never called for what `flush` threw away.
    func enqueue(_ buffer: AVAudioPCMBuffer, movesMouth: Bool, played: (@Sendable () -> Void)?)
    /// Silence at once; what was waiting is lost.
    func flush()
    /// Silence at once, and later on from the same point.
    func hold(_ on: Bool)
    /// 0.8…1.3, with the same pitch.
    func setSpeed(_ speed: Double)
    /// 0…1, how loud the voice is at this instant.
    func mouthLevel() -> Double
}

enum VoiceFormat {
    static let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
}

/// Plays nothing but takes the same time: the simulator of a cloud Mac has no sound.
final class ClockOutput: VoiceOutput, @unchecked Sendable {
    private struct Piece {
        let end: Double
        let played: (@Sendable () -> Void)?
    }

    private let queue = DispatchQueue(label: "voice.clock")
    private let lock = NSLock()
    private let mouth = MouthTrack()
    private var pieces: [Piece] = []
    private var before = 0.0
    private var since: Date? = Date()
    private var speed = 1.0
    private var timer: DispatchSourceTimer?

    init() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.advance() }
        timer.resume()
        self.timer = timer
    }

    deinit { timer?.cancel() }

    var position: Double { lock.withLock { now } }

    private var now: Double { before + (since.map { Date().timeIntervalSince($0) } ?? 0) * speed }

    func enqueue(_ buffer: AVAudioPCMBuffer, movesMouth: Bool, played: (@Sendable () -> Void)?) {
        lock.withLock {
            let start = max(pieces.last?.end ?? 0, now)
            pieces.append(Piece(end: start + buffer.seconds, played: played))
            if movesMouth { mouth.append(buffer, now: Int64(start * VoiceFormat.output.sampleRate)) }
        }
    }

    func flush() {
        lock.withLock {
            pieces = []
            before = 0
            since = Date()
            mouth.reset()
        }
    }

    func hold(_ on: Bool) {
        lock.withLock {
            if on, since != nil {
                before = now
                since = nil
            } else if !on, since == nil {
                since = Date()
            }
        }
    }

    func setSpeed(_ speed: Double) {
        lock.withLock {
            before = now
            if since != nil { since = Date() }
            self.speed = speed
        }
    }

    func mouthLevel() -> Double { mouth.level(at: Int64(position * VoiceFormat.output.sampleRate)) }

    private func advance() {
        let done = lock.withLock { () -> [Piece] in
            let done = pieces.prefix { $0.end <= now }
            pieces.removeFirst(done.count)
            return Array(done)
        }
        done.forEach { $0.played?() }
    }
}
