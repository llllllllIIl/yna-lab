import AVFAudio

/// The only type allowed to configure AVAudioSession.
@MainActor
final class AudioSessionOwner {
    enum Use: Equatable { case none, playback, call }
    private(set) var use: Use = .none

    func take(_ new: Use) throws {
        let s = AVAudioSession.sharedInstance()
        switch new {
        case .none:
            try? s.setActive(false, options: .notifyOthersOnDeactivation)
        case .playback:
            try s.setCategory(.playback, mode: .default)
            try s.setActive(true)
        case .call:
            try s.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
            try? s.setPreferredIOBufferDuration(0.02)
            try? s.setPrefersNoInterruptionsFromSystemAlerts(true)
            try? s.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try s.setActive(true)
            routeToSpeakerIfAlone()
        }
        use = new
    }

    /// Speaker only when nothing is plugged in or connected.
    func routeToSpeakerIfAlone() {
        let s = AVAudioSession.sharedInstance()
        let builtIn: Set<AVAudioSession.Port> = [.builtInReceiver, .builtInSpeaker]
        let alone = s.currentRoute.outputs.allSatisfy { builtIn.contains($0.portType) }
        try? s.overrideOutputAudioPort(alone ? .speaker : .none)
    }
}
