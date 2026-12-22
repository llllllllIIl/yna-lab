import AVFoundation
import Observation

/// The video of the card in front. It plays by itself, silent and without disturbing the music of the phone, until the user turns its sound on.
@MainActor
@Observable
final class CardVideo {
    private(set) var id: String?
    private(set) var player: AVPlayer?
    private(set) var seconds = 0.0
    private(set) var isPaused = false
    /// Chosen by the user, for all the videos until the page is closed.
    private(set) var hasSound = false

    @ObservationIgnored private let library: PhotoLibrary
    @ObservationIgnored private let sound: AudioSessionOwner?
    @ObservationIgnored private var request: PhotoRequest?
    @ObservationIgnored private var lease: AudioSessionOwner.Lease?
    @ObservationIgnored private var ready: NSKeyValueObservation?
    @ObservationIgnored private var end: NSObjectProtocol?
    @ObservationIgnored private var ticks: Any?
    /// The card is being pulled, or something covers the page.
    @ObservationIgnored private var isHeld = false

    init(_ library: PhotoLibrary, sound: AudioSessionOwner?) {
        self.library = library
        self.sound = sound
    }

    func start(_ item: PhotoItem) {
        guard item.isVideo, item.id != id else { return }
        stop()
        id = item.id
        request = library.video(item.id) { [weak self] film in
            guard let self, self.id == item.id, let film else { return }
            self.prepare(film)
        }
    }

    private func prepare(_ film: AVPlayerItem) {
        let player = AVPlayer(playerItem: film)
        player.isMuted = true
        player.actionAtItemEnd = .none
        self.player = player
        ready = film.observe(\.status, options: [.initial, .new]) { [weak self] film, _ in
            guard film.status == .readyToPlay else { return }
            Task { @MainActor in self?.begin(film) }
        }
        end = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: film, queue: .main) { [weak player] _ in
            player?.seek(to: .zero)
        }
        ticks = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.seconds = max(0, time.seconds) }
        }
    }

    private func begin(_ film: AVPlayerItem) {
        guard let player, player.currentItem === film else { return }
        applySound()
        if !isPaused, !isHeld { player.play() }
    }

    func stop() {
        request?.cancel()
        request = nil
        ready = nil
        if let end { NotificationCenter.default.removeObserver(end) }
        end = nil
        if let ticks { player?.removeTimeObserver(ticks) }
        ticks = nil
        player?.pause()
        player = nil
        id = nil
        seconds = 0
        isPaused = false
        letSoundGo()
    }

    func togglePause() {
        guard let player else { return }
        isPaused.toggle()
        if isPaused { player.pause() } else if !isHeld { player.play() }
    }

    func hold(_ on: Bool) {
        guard isHeld != on else { return }
        isHeld = on
        if on { player?.pause() } else if !isPaused { player?.play() }
    }

    func toggleSound() {
        hasSound.toggle()
        applySound()
    }

    private func applySound() {
        if hasSound, lease == nil {
            lease = try? sound?.take(.preview) { [weak self] paused in self?.player?.isMuted = paused }
            if sound != nil, lease == nil { hasSound = false }
        }
        if !hasSound { letSoundGo() }
        // Muting is not enough: with its sound track on, even a silent video stops the music of other apps.
        for track in player?.currentItem?.tracks ?? [] where track.assetTrack?.mediaType == .audio { track.isEnabled = hasSound }
        player?.isMuted = !hasSound || lease?.isPaused == true
    }

    private func letSoundGo() {
        sound?.release(lease)
        lease = nil
    }
}
