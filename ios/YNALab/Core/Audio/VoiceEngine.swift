@preconcurrency import AVFAudio

/// One engine for a whole call: Claude's voice out and the microphone in, so that the phone can remove the one from the other.
/// Without the microphone it plays samples of voices, with it but without `cancelsEcho` it serves the dictation.
final class VoiceEngine: VoiceOutput, @unchecked Sendable {
    enum Failure: Error { case noMicrophone, engine(String) }

    struct Options: OptionSet {
        let rawValue: Int
        static let microphone = Options(rawValue: 1)
        static let cancelsEcho = Options(rawValue: 2)
    }

    /// A private copy with one channel, on the microphone's own thread. Set it before `start`.
    var onMicrophone: (@Sendable (AVAudioPCMBuffer) -> Void)?
    /// The system changed or stopped the engine: start again. On the main queue.
    var onNeedsRestart: (@MainActor () -> Void)?

    private let options: Options
    private let queue = DispatchQueue(label: "voice.engine", qos: .userInitiated)
    private let mouth = MouthTrack()
    /// Guards what is read from other threads.
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var tempo: AVAudioUnitTimePitch?
    private var observer: NSObjectProtocol?
    private var generation = 0
    private var speed = 1.0
    private var isMuted = false
    private var isHeld = false
    private var lastPosition = 0.0
    /// Flushes asked and not done yet: until then the player still counts from the old beginning.
    private var flushes = 0
    private var echo = false
    /// From the player to the ear, in samples.
    private var latency: Int64 = 0

    init(_ options: Options) { self.options = options }

    /// Claude's voice does not come back from the microphone: the user can speak over it.
    var cancelsEcho: Bool { lock.withLock { echo } }

    // MARK: Life

    func start() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async { done.resume(with: Result { try self.startNow() }) }
        }
    }

    func stop() async {
        await withCheckedContinuation { done in
            queue.async {
                self.stopNow()
                done.resume()
            }
        }
    }

    private func startNow() throws {
        stopNow()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let tempo = AVAudioUnitTimePitch()
        tempo.rate = Float(speed)
        engine.attach(player)
        engine.attach(tempo)
        engine.connect(player, to: tempo, format: VoiceFormat.output)
        engine.connect(tempo, to: engine.mainMixerNode, format: VoiceFormat.output)
        var hasEchoCancelling = false
        if options.contains(.microphone) {
            let input = engine.inputNode
            #if !targetEnvironment(simulator)
            if options.contains(.cancelsEcho) {
                do {
                    try input.setVoiceProcessingEnabled(true) // only with the engine stopped
                    input.isVoiceProcessingAGCEnabled = true
                    input.voiceProcessingOtherAudioDuckingConfiguration = AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
                    input.isVoiceProcessingInputMuted = isMuted
                    hasEchoCancelling = true
                } catch {
                    PhoneLog.warning(.audio, "no echo cancelling", ["code": String((error as NSError).code)])
                }
                // The voice unit may have changed the formats around it.
                engine.connect(tempo, to: engine.mainMixerNode, format: VoiceFormat.output)
            }
            #endif
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noMicrophone }
            let hear = onMicrophone
            let refusal = ObjCTry {
                input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                    if let copy = buffer.firstChannel() { hear?(copy) }
                }
            }
            if let refusal { throw Failure.engine(refusal.reason ?? "tap") }
        }
        engine.prepare()
        var failure: Error?
        if let refusal = ObjCTry({ do { try engine.start() } catch { failure = error } }) { failure = Failure.engine(refusal.reason ?? "start") }
        if failure == nil, let refusal = ObjCTry({ player.play() }) { failure = Failure.engine(refusal.reason ?? "play") }
        if let failure {
            if options.contains(.microphone) { engine.inputNode.removeTap(onBus: 0) }
            engine.stop()
            throw failure
        }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            // Never touch the engine inside this callback: only ask for a restart.
            MainActor.assumeIsolated { self?.onNeedsRestart?() }
        }
        lock.withLock {
            self.engine = engine
            self.player = player
            self.tempo = tempo
            echo = hasEchoCancelling
            latency = Int64(AVAudioSession.sharedInstance().outputLatency * VoiceFormat.output.sampleRate)
            isHeld = false
            lastPosition = 0
        }
    }

    private func stopNow() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        generation += 1
        mouth.reset()
        let (engine, player) = lock.withLock { () -> (AVAudioEngine?, AVAudioPlayerNode?) in
            let was = (self.engine, self.player)
            (self.engine, self.player, tempo, echo) = (nil, nil, nil, false)
            return was
        }
        guard let engine else { return }
        if options.contains(.microphone) { engine.inputNode.removeTap(onBus: 0) }
        player?.stop()
        engine.stop()
        #if !targetEnvironment(simulator)
        if options.contains(.cancelsEcho) { try? engine.inputNode.setVoiceProcessingEnabled(false) }
        #endif
    }

    func setMuted(_ muted: Bool) {
        queue.async { [self] in
            isMuted = muted
            #if !targetEnvironment(simulator)
            if cancelsEcho { engine?.inputNode.isVoiceProcessingInputMuted = muted }
            #endif
        }
    }

    // MARK: VoiceOutput

    var position: Double {
        lock.withLock {
            guard flushes == 0 else { return 0 }
            if !isHeld, let sample = Self.sample(of: player) { lastPosition = Double(sample) / VoiceFormat.output.sampleRate }
            return lastPosition
        }
    }

    func enqueue(_ buffer: AVAudioPCMBuffer, movesMouth: Bool, played: (@Sendable () -> Void)?) {
        queue.async { [self] in
            guard let player, engine?.isRunning == true else { return }
            let mine = generation
            if movesMouth { mouth.append(buffer, now: Self.sample(of: player)) }
            player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                guard let self else { return }
                queue.async { if mine == self.generation { played?() } }
            }
        }
    }

    func flush() {
        lock.withLock { flushes += 1 }
        queue.async { [self] in
            generation += 1
            mouth.reset()
            player?.stop()
            play()
            lock.withLock {
                lastPosition = 0
                isHeld = false
                flushes -= 1
            }
        }
    }

    func hold(_ on: Bool) {
        queue.async { [self] in
            lock.withLock {
                if on, !isHeld, let sample = Self.sample(of: player) { lastPosition = Double(sample) / VoiceFormat.output.sampleRate }
                isHeld = on
            }
            if on { player?.pause() } else { play() }
        }
    }

    func setSpeed(_ speed: Double) {
        queue.async { [self] in
            self.speed = speed
            tempo?.rate = Float(speed)
        }
    }

    func mouthLevel() -> Double {
        let sample = lock.withLock { isHeld ? nil : Self.sample(of: player).map { $0 - latency } }
        return sample.map(mouth.level(at:)) ?? 0
    }

    /// The player refuses with an exception when the engine was stopped by the system in the meantime.
    private func play() {
        guard let player, engine?.isRunning == true else { return }
        _ = ObjCTry { player.play() }
    }

    private static func sample(of player: AVAudioPlayerNode?) -> Int64? {
        guard let player, let node = player.lastRenderTime, node.isSampleTimeValid, let time = player.playerTime(forNodeTime: node), time.sampleRate > 0 else { return nil }
        return max(0, Int64(Double(time.sampleTime) * VoiceFormat.output.sampleRate / time.sampleRate))
    }
}
