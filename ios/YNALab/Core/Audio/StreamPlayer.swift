import AVFoundation
import MediaPlayer
import Observation

/// Plays the PC's audio stream; keeps going with the screen locked and resumes after interruptions.
@MainActor
@Observable
final class StreamPlayer {
    private(set) var isPlaying = false
    @ObservationIgnored private var state = PlayerState()
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            let type = AVAudioSession.InterruptionType(rawValue: info[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0)
            let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated {
                if type == .began { self?.apply(.interruptionBegan) }
                if type == .ended { self?.apply(.interruptionEnded(shouldResume: options.contains(.shouldResume))) }
            }
        })
        observers.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply(.streamFailed) }
        })
        observers.append(center.addObserver(forName: AVPlayerItem.playbackStalledNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply(.streamFailed) }
        })
    }

    func play(url: URL) {
        self.url = url
        apply(.userPlay)
    }

    func stop() { apply(.userStop) }

    private func apply(_ event: PlayerState.Event) {
        switch state.handle(event) {
        case .none: break
        case .start, .restart: start()
        case .stop: halt()
        }
        isPlaying = state.mode == .playing
    }

    private func start() {
        guard let url else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 2
        if player == nil { player = AVPlayer() }
        player?.replaceCurrentItem(with: item)
        player?.automaticallyWaitsToMinimizeStalling = true
        player?.play()
    }

    private func halt() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
    }
}

/// Lock-screen and Control Center: shows the PC's song and forwards the buttons to the PC.
@MainActor
enum NowPlaying {
    static func update(_ media: MediaState?, artwork: UIImage?) {
        guard let media, let title = media.title else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: media.artist ?? "",
            MPMediaItemPropertyPlaybackDuration: Double(media.durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(media.positionMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: media.isPlaying ? 1.0 : 0.0,
        ]
        if let artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    static func connect(_ send: @escaping @MainActor (MediaCommand) -> Void) {
        let c = MPRemoteCommandCenter.shared()
        c.togglePlayPauseCommand.addTarget { _ in MainActor.assumeIsolated { send(.toggle) }; return .success }
        c.playCommand.addTarget { _ in MainActor.assumeIsolated { send(.play) }; return .success }
        c.pauseCommand.addTarget { _ in MainActor.assumeIsolated { send(.pause) }; return .success }
        c.nextTrackCommand.addTarget { _ in MainActor.assumeIsolated { send(.next) }; return .success }
        c.previousTrackCommand.addTarget { _ in MainActor.assumeIsolated { send(.previous) }; return .success }
    }
}
