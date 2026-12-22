import AVFAudio
import QuartzCore

/// Microphone (echo-cancelled) in, assistant's voice out, for the whole call.
final class CallAudioEngine: @unchecked Sendable {
    enum Failure: Error { case noMicrophone, engine(String) }

    /// Private mono Float32 copy. Called on the tap thread.
    var onMic: ((AVAudioPCMBuffer) -> Void)?
    /// The system reconfigured or stopped the engine: call start() again. Main queue.
    var onNeedsRestart: (() -> Void)?
    private(set) var echoCancelled = false

    static let voiceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!

    private let queue = DispatchQueue(label: "call.audio", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var observer: NSObjectProtocol?
    private let mouth = MouthTrack()
    private var generation = 0

    func start() async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async { c.resume(with: Result { try self.startOnQueue() }) }
        }
    }

    func stop() async {
        await withCheckedContinuation { c in queue.async { self.stopOnQueue(); c.resume() } }
    }

    private func startOnQueue() throws {
        stopOnQueue()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let input = engine.inputNode
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: Self.voiceFormat)

        #if targetEnvironment(simulator)
        echoCancelled = false
        #else
        do {
            try input.setVoiceProcessingEnabled(true)              // engine must be stopped
            input.isVoiceProcessingAGCEnabled = true
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            echoCancelled = true
        } catch { echoCancelled = false }                          // half duplex, see 6.3
        // The voice unit can change formats: connect again after enabling it.
        engine.connect(player, to: engine.mainMixerNode, format: Self.voiceFormat)
        #endif

        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noMicrophone }
        if let e = ObjCTry.run({
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                if let copy = Self.mono(buffer) { self?.onMic?(copy) }
            }
        }) { throw Failure.engine(e.reason ?? "tap") }

        engine.prepare()
        var failure: Error?
        if let e = ObjCTry.run({ do { try engine.start() } catch { failure = error } }) { failure = Failure.engine(e.reason ?? "start") }
        if let failure { input.removeTap(onBus: 0); throw failure }
        player.play()

        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) {
            [weak self] _ in self?.onNeedsRestart?()               // never touch the engine inside this callback
        }
        self.engine = engine
        self.player = player
        mouth.reset()
    }

    private func stopOnQueue() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        generation += 1
        mouth.reset()
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        player?.stop()
        engine.stop()
        #if !targetEnvironment(simulator)
        try? engine.inputNode.setVoiceProcessingEnabled(false)
        #endif
        player = nil
        self.engine = nil
    }

    func setMuted(_ muted: Bool) {
        queue.async { if self.echoCancelled { self.engine?.inputNode.isVoiceProcessingInputMuted = muted } }
    }

    /// `buffer` must be in `voiceFormat`. `played` runs when it has really been heard, not when flushed.
    func enqueue(_ buffer: AVAudioPCMBuffer, played: (@Sendable () -> Void)? = nil) {
        queue.async { [self] in
            guard let player, engine?.isRunning == true else { return }
            let mine = generation
            mouth.append(buffer, now: Self.position(of: player))
            player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                guard let self else { return }
                self.queue.async { if mine == self.generation { played?() } }
            }
        }
    }

    /// Barge-in: silence at once.
    func flush() {
        queue.async { [self] in
            generation += 1
            player?.stop()
            player?.play()
            mouth.reset()
        }
    }

    /// 0…1, for the face. Call from TimelineView.
    func mouthLevel() -> Float {
        guard let player, let now = Self.position(of: player) else { return 0 }
        let latency = AVAudioSession.sharedInstance().outputLatency
        return mouth.level(at: now - Int64(latency * Self.voiceFormat.sampleRate))
    }

    private static func position(of player: AVAudioPlayerNode) -> Int64? {
        guard let node = player.lastRenderTime, node.isSampleTimeValid, let t = player.playerTime(forNodeTime: node) else { return nil }
        return Int64(Double(t.sampleTime) * voiceFormat.sampleRate / t.sampleRate)
    }

    private static func mono(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard b.frameLength > 0, let src = b.floatChannelData,
              let f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: b.format.sampleRate, channels: 1, interleaved: false),
              let out = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: b.frameLength), let dst = out.floatChannelData else { return nil }
        out.frameLength = b.frameLength
        let n = Int(b.frameLength), step = b.stride
        if step == 1 { dst[0].update(from: src[0], count: n) } else { for i in 0..<n { dst[0][i] = src[0][i * step] } }
        return out
    }
}
