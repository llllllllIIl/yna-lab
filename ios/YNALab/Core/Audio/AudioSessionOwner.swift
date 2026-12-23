import AVFAudio

/// The only place that configures AVAudioSession. Whoever needs sound takes a lease; the most important one
/// decides, the others are told to pause and later to go on.
@MainActor
final class AudioSessionOwner {
    enum Use: Int, Comparable {
        /// The PC's sound on the phone.
        case playback = 1
        /// A ringtone sample, a video with sound.
        case preview
        /// The alarm's call ringing inside the app.
        case ring
        /// Words spoken into a field.
        case dictation
        case call

        static func < (a: Use, b: Use) -> Bool { a.rawValue < b.rawValue }
    }

    @MainActor
    final class Lease {
        let use: Use
        fileprivate let paused: @MainActor (Bool) -> Void
        fileprivate(set) var isPaused = false

        fileprivate init(use: Use, paused: @escaping @MainActor (Bool) -> Void) {
            self.use = use
            self.paused = paused
        }
    }

    private var leases: [Lease] = []
    private var configured: Use?

    /// `paused(true)`: somebody more important needs the sound, stop now. `paused(false)`: go on.
    func take(_ use: Use, paused: @escaping @MainActor (Bool) -> Void = { _ in }) throws -> Lease {
        let lease = Lease(use: use, paused: paused)
        leases.append(lease)
        do {
            try apply()
        } catch {
            leases.removeAll { $0 === lease }
            try? apply()
            throw error
        }
        return lease
    }

    func release(_ lease: Lease?) {
        guard let lease, leases.contains(where: { $0 === lease }) else { return }
        leases.removeAll { $0 === lease }
        try? apply()
    }

    /// After a phone call or a reset of the system's sound the category must be set again.
    func reassert() throws {
        configured = nil
        try apply()
    }

    private func apply() throws {
        let top = leases.map(\.use).max()
        for lease in leases where lease.use < (top ?? lease.use) && !lease.isPaused {
            lease.isPaused = true
            lease.paused(true)
        }
        if top != configured { try configure(top) }
        for lease in leases where lease.use == top && lease.isPaused {
            lease.isPaused = false
            lease.paused(false)
        }
    }

    private func configure(_ use: Use?) throws {
        let session = AVAudioSession.sharedInstance()
        configured = nil
        switch use {
        case nil:
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        case .call:
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
            try? session.setPreferredIOBufferDuration(0.02)
            try? session.setPrefersNoInterruptionsFromSystemAlerts(true)
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try session.setActive(true)
            routeToSpeakerIfAlone()
        case .dictation:
            // The iPhone's own microphone: headphones keep their good sound for later and hear worse.
            try session.setCategory(.record, mode: .default)
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try session.setActive(true)
        case .playback, .preview, .ring:
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        }
        configured = use
    }

    /// The loudspeaker, unless headphones or a car are connected.
    func routeToSpeakerIfAlone() {
        let session = AVAudioSession.sharedInstance()
        let own: Set<AVAudioSession.Port> = [.builtInReceiver, .builtInSpeaker]
        let alone = session.currentRoute.outputs.allSatisfy { own.contains($0.portType) }
        try? session.overrideOutputAudioPort(alone ? .speaker : .none)
    }
}
