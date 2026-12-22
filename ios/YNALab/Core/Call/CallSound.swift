@preconcurrency import AVFAudio

/// The sound of a call from its beginning to its end: takes it, keeps it through headphones, phone calls and resets of the
/// system, says when it is gone and when it is back.
@MainActor
final class CallSound {
    enum State: Equatable {
        case off
        case on
        /// Somebody else has the sound, or it could not be started again.
        case stopped
    }

    private(set) var state = State.off
    /// Also on the first start.
    var onState: (State) -> Void = { _ in }
    var onRoute: () -> Void = {}

    /// The same object for the whole call; it accepts sound only while `state` is `.on`.
    let output: any VoiceOutput
    /// nil in the simulator, that has no microphone.
    private let engine: VoiceEngine?
    private let owner: AudioSessionOwner
    private var lease: AudioSessionOwner.Lease?
    private var watch: SoundWatch?
    private var restart: Task<Void, Never>?
    /// Restarts of the last seconds: a device that keeps changing its mind must not keep us busy for ever.
    private var recent: [Date] = []

    init(owner: AudioSessionOwner, onMicrophone: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        self.owner = owner
        #if targetEnvironment(simulator)
        engine = nil
        output = ClockOutput()
        #else
        let engine = VoiceEngine([.microphone, .cancelsEcho])
        engine.onMicrophone = onMicrophone
        self.engine = engine
        output = engine
        #endif
    }

    /// Claude's voice does not reach the microphone: the user can talk over it.
    var cancelsEcho: Bool { engine?.cancelsEcho ?? true }

    func start() async {
        guard state == .off else { return }
        watch = SoundWatch { [weak self] in self?.handle($0) }
        engine?.onNeedsRestart = { [weak self] in self?.again(after: .milliseconds(150)) }
        do {
            lease = try owner.take(.call)
            try await engine?.start()
            guard watch != nil else { return await release() } // the call ended in the meantime
            set(.on)
        } catch {
            log(error)
            guard watch != nil else { return await release() }
            set(.stopped)
            again(after: .milliseconds(500))
        }
    }

    /// Can be called more than once.
    func stop() {
        guard watch != nil else { return }
        watch?.stop()
        watch = nil
        restart?.cancel()
        state = .off
        Task { await release() }
    }

    func setMuted(_ on: Bool) { engine?.setMuted(on) }

    /// The user touched "Riprova", or the app came back.
    func resume() {
        guard state == .stopped else { return }
        again(after: .zero)
    }

    /// First the engine, then the session: the other order leaves the system waiting.
    private func release() async {
        await engine?.stop()
        owner.release(lease)
        lease = nil
    }

    private func handle(_ event: SoundWatch.Event) {
        PhoneLog.info(.audio, "sound", ["event": "\(event)"])
        switch event {
        case .taken:
            restart?.cancel()
            set(.stopped)
        case .givenBack: again(after: .milliseconds(200)) // whatever the system suggests: the user is in a call
        case .routeChanged:
            onRoute()
            again(after: .milliseconds(150))
        case .wasReset: again(after: .milliseconds(300))
        case .appIsBack: resume()
        }
    }

    private func again(after delay: Duration) {
        restart?.cancel()
        recent.removeAll { $0.timeIntervalSinceNow < -10 }
        guard recent.count < 10 else {
            set(.stopped)
            return PhoneLog.error(.audio, "too many restarts")
        }
        recent.append(Date())
        restart = Task { [weak self] in
            for wait in [delay, .milliseconds(500), .seconds(1), .seconds(2), .seconds(4)] {
                try? await Task.sleep(for: wait)
                guard let self, !Task.isCancelled, watch != nil else { return }
                do {
                    if lease == nil { lease = try owner.take(.call) } else { try owner.reassert() }
                    try await engine?.start()
                    guard !Task.isCancelled else { return }
                    onRoute()
                    return set(.on, again: true)
                } catch {
                    log(error)
                    set(.stopped)
                }
            }
        }
    }

    /// `again`: the engine is a new one, what it was playing must be given to it once more.
    private func set(_ new: State, again: Bool = false) {
        guard new != state || again else { return }
        state = new
        onState(new)
    }

    private func log(_ error: Error) {
        PhoneLog.error(.audio, "the sound did not start", ["error": String(describing: error).prefix(200).description, "code": String((error as NSError).code)])
    }
}
