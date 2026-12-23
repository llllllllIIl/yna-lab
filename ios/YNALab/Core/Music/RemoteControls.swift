import MediaPlayer

/// The song and its keys on the lock screen, in Control Center and on the headphones, while the phone plays the PC.
@MainActor
final class RemoteControls {
    enum Command {
        case play, pause, toggle, next, previous
        case seek(TimeInterval)
    }

    var onCommand: (Command) -> Void = { _ in }
    private var isConnected = false

    func show(_ song: MediaState?, position: TimeInterval, cover: UIImage?) {
        connect()
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = song?.canNext ?? true
        center.previousTrackCommand.isEnabled = song?.canPrevious ?? true
        center.changePlaybackPositionCommand.isEnabled = song?.canSeek ?? false
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.map(\.name) ?? "Audio del PC",
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let song {
            info[MPMediaItemPropertyArtist] = song.artist
            info[MPMediaItemPropertyAlbumTitle] = song.album
            info[MPNowPlayingInfoPropertyPlaybackRate] = song.isPlaying ? 1.0 : 0.0
            if song.durationMs > 0 {
                info[MPMediaItemPropertyPlaybackDuration] = Double(song.durationMs) / 1000
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
            }
        }
        if let cover { info[MPMediaItemPropertyArtwork] = Self.artwork(cover) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func hide() { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }

    private func connect() {
        guard !isConnected else { return }
        isConnected = true
        let center = MPRemoteCommandCenter.shared()
        add(center.playCommand) { _ in .play }
        add(center.pauseCommand) { _ in .pause }
        add(center.togglePlayPauseCommand) { _ in .toggle }
        add(center.nextTrackCommand) { _ in .next }
        add(center.previousTrackCommand) { _ in .previous }
        add(center.changePlaybackPositionCommand) { ($0 as? MPChangePlaybackPositionCommandEvent).map { .seek($0.positionTime) } }
    }

    /// The system does not say on which thread it calls.
    private nonisolated func add(_ command: MPRemoteCommand, _ meaning: @escaping (MPRemoteCommandEvent) -> Command?) {
        command.addTarget { [weak self] event in
            guard let meaning = meaning(event) else { return .commandFailed }
            Task { @MainActor in self?.onCommand(meaning) }
            return .success
        }
    }

    private nonisolated static func artwork(_ cover: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: cover.size) { _ in cover }
    }
}
