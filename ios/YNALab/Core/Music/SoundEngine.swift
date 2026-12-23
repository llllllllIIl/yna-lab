import AVFAudio

/// From the buffer to the loudspeaker: equalizer, limiter, volume.
@MainActor
final class SoundEngine {
    enum Failure: Error { case engine(String) }

    let buffer = SoundBuffer()
    /// The system stopped it: another output, other headphones.
    var onStop: () -> Void = {}

    private var engine: AVAudioEngine?
    private var eq: AVAudioUnitEQ?
    private var gains = Array(repeating: 0.0, count: EqMath.bands.count)
    private var glide: Task<Void, Never>?
    private var watch: (any NSObjectProtocol)?
    private let makeEngine: () -> AVAudioEngine

    /// The tests give an engine that plays into memory.
    init(makeEngine: @escaping () -> AVAudioEngine = AVAudioEngine.init) { self.makeEngine = makeEngine }

    var isRunning: Bool { engine?.isRunning == true }

    var volume = 1.0 {
        didSet { engine?.mainMixerNode.outputVolume = Float(volume) }
    }

    func start(sampleRate: Double) throws {
        stop()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { throw Failure.engine("format") }
        let engine = makeEngine()
        let source = Self.source(buffer, format)
        let eq = AVAudioUnitEQ(numberOfBands: EqMath.bands.count)
        for (band, frequency) in zip(eq.bands, EqMath.bands) {
            band.filterType = .parametric
            band.frequency = Float(min(frequency, sampleRate * 0.45))
            band.bandwidth = Float(EqMath.octaves)
            band.bypass = false
        }
        let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        var failure: Error?
        let refusal = ObjCTry {
            engine.attach(source)
            engine.attach(eq)
            engine.attach(limiter)
            engine.connect(source, to: eq, format: format)
            engine.connect(eq, to: limiter, format: format)
            engine.connect(limiter, to: engine.mainMixerNode, format: format)
            engine.prepare()
            do { try engine.start() } catch { failure = error }
        }
        if let refusal { throw Failure.engine(refusal.reason ?? "start") }
        if let failure { throw failure }
        engine.mainMixerNode.outputVolume = Float(volume)
        self.engine = engine
        self.eq = eq
        write(gains)
        watch = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.onStop() }
        }
    }

    func stop() {
        glide?.cancel()
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil
        if let engine { _ = ObjCTry { engine.stop() } }
        engine = nil
        eq = nil
    }

    /// Goes there in a tenth of a second: a jump would click.
    func equalize(_ wanted: [Double]) {
        glide?.cancel()
        let from = gains
        guard eq != nil else {
            gains = wanted
            return
        }
        glide = Task { [weak self] in
            for step in 1...8 {
                self?.write(zip(from, wanted).map { $0 + ($1 - $0) * Double(step) / 8 })
                try? await Task.sleep(for: .milliseconds(12))
                if Task.isCancelled { return }
            }
        }
    }

    private func write(_ gains: [Double]) {
        self.gains = gains
        guard let eq else { return }
        for (band, gain) in zip(eq.bands, gains) { band.gain = Float(gain) }
        eq.globalGain = Float(EqMath.preamp(gains))
    }

    /// Outside of the main actor: the block runs on the thread of the sound.
    private nonisolated static func source(_ buffer: SoundBuffer, _ format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, count, list in
            let out = UnsafeMutableAudioBufferListPointer(list)
            guard out.count == 2, let left = out[0].mData, let right = out[1].mData else { return noErr }
            buffer.read(Int(count), left: left.assumingMemoryBound(to: Float.self), right: right.assumingMemoryBound(to: Float.self))
            return noErr
        }
    }
}
