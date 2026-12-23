import Observation
import UIKit

/// The PC's music: what plays, the keys, and the PC's sound on the phone.
@MainActor
@Observable
final class MusicModel {
    // MARK: What plays

    /// nil: nothing plays on the PC, or it was never asked.
    private(set) var song: MediaState?
    /// When `song` had its position.
    private(set) var songAt = Date()
    private(set) var cover: UIImage?
    private(set) var light: PictureLight?
    /// Volume of the PC, 0…1.
    private(set) var volume = 0.5
    /// Spotify's ads are silenced by the PC; nil until it is known.
    private(set) var mutesAds: Bool?

    // MARK: On the phone

    let sound: PCSound
    /// The PC's sound comes out of the phone, or is about to.
    var isListening: Bool { sound.isOn }
    /// How loud it is on the phone, 0…1, apart from the iPhone's own volume.
    var loudness = 1.0 {
        didSet {
            sound.engine.volume = loudness * loudness
            defaults.set(loudness, forKey: Key.loudness)
        }
    }
    private(set) var equalizer = EqChoice()
    /// While the finger holds "Senti l'originale".
    var hearsOriginal = false {
        didSet { if hearsOriginal != oldValue { applyEqualizer() } }
    }

    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private let events: EventStream
    @ObservationIgnored private let banners: Banners
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let remote = RemoteControls()
    @ObservationIgnored private var foresight: Foresight?
    @ObservationIgnored private var truth: Task<Void, Never>?
    @ObservationIgnored private var coverID: String?
    @ObservationIgnored private var coverTask: Task<Void, Never>?
    @ObservationIgnored private var volumeSender: LatestValueSender<Int>?
    /// The finger is on the volume, or left it a moment ago: the PC's old values must not move it back.
    @ObservationIgnored private var volumeIsMineUntil = Date.distantPast
    @ObservationIgnored private var watchesForSound = false

    private enum Key { static let loudness = "phoneLoudness" }

    init(connection: Connection, events: EventStream, sound owner: AudioSessionOwner, banners: Banners,
         defaults: UserDefaults = .standard, engine: SoundEngine? = nil) {
        let engine = engine ?? SoundEngine()
        self.connection = connection
        self.events = events
        self.banners = banners
        self.defaults = defaults
        sound = PCSound(connection: connection, sound: owner, engine: engine)
        if let saved = defaults.object(forKey: Key.loudness) as? Double { loudness = min(1, max(0, saved)) }
        engine.volume = loudness * loudness
        if let saved = EqChoice.read(defaults) { equalizer = saved }
        applyEqualizer()
        sound.onEnd = { [weak self] reason in
            self?.soundChanged()
            self?.banners.problem("Audio del PC interrotto", reason)
        }
        remote.onCommand = { [weak self] in self?.obey($0) }
        connection.onChange { [weak self] in if $0 == .online { self?.takeOldEqualizer() } }
        followEvents()
    }

    // MARK: The PC tells

    /// Runs while the page is in front.
    func follow() async {
        events.watch(.media)
        defer { events.unwatch(.media) }
        if mutesAds == nil { mutesAds = (try? await connection.client.settings())?.adMute }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }

    /// Also with the screen off: the lock screen shows the song.
    private func followEvents() {
        withObservationTracking {
            _ = (events.media, events.mediaAt, events.volume)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.hear()
                self?.followEvents()
            }
        }
    }

    private func hear() {
        if let percent = events.volume, Date() > volumeIsMineUntil { volume = Double(percent) / 100 }
        if let foresight, let new = events.media, foresight.isTrue(of: new, since: events.mediaAt) { self.foresight = nil }
        show()
    }

    /// From the PC's news and from what the last command should have done.
    private func show() {
        var new = events.media, at = events.mediaAt
        if let foresight, let song = new { (new, at) = foresight.apply(to: song, since: at) }
        if song != new { song = new }
        if songAt != at { songAt = at }
        loadCover()
        if isListening { remote.show(song, position: position(at: Date()), cover: cover) }
    }

    func position(at date: Date) -> TimeInterval { song?.position(at: date, since: songAt) ?? 0 }

    /// The old cover stays until the new one is ready.
    private func loadCover() {
        guard let song, song.hasArtwork else {
            guard coverID != nil else { return }
            coverTask?.cancel()
            coverID = nil
            cover = nil
            light = nil
            return
        }
        guard let id = song.artworkId, id != coverID else { return }
        coverID = id
        coverTask?.cancel()
        coverTask = Task { [weak self, client = connection.client] in
            do {
                let data = try await client.artwork(id: id)
                guard let picture = await UIImage(data: data)?.byPreparingForDisplay() else { return }
                let light = await PictureLight.make(from: picture)
                guard let self, !Task.isCancelled else { return }
                self.cover = picture
                self.light = light
                self.show()
            } catch {
                // Asked again with the next news.
                if !Task.isCancelled { self?.coverID = nil }
            }
        }
    }

    // MARK: Commands

    func send(_ command: MediaCommand) {
        guard let song = events.media else {
            // Nothing plays: "play" is still worth trying, some players wake up.
            return order { try await $0.media(command) }
        }
        foresee(Foresight.of(command, on: self.song ?? song, since: songAt, now: Date()))
        order { try await $0.media(command) }
    }

    func seek(to seconds: TimeInterval) {
        guard let song, song.canSeek != false else { return }
        let to = Int64(max(0, min(seconds * 1000, Double(song.durationMs))))
        var new = Foresight(at: Date())
        new.position = to
        foresee(new)
        order { try await $0.seek(toMs: to) }
    }

    /// Opens Spotify on the PC, with a search when there are words.
    func openSpotify(_ query: String = "") {
        let words = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        order(done: words.isEmpty ? "Apro Spotify sul PC" : "Apro la ricerca sul PC") { try await $0.openMusicSearch(words) }
    }

    func setAdMute(_ on: Bool) {
        let old = mutesAds
        mutesAds = on
        Task {
            do { try await connection.client.setAdMute(on) } catch {
                mutesAds = old
                banners.problem(error)
            }
        }
    }

    /// `isLast`: the finger has left.
    func setVolume(_ new: Double, isLast: Bool = false) {
        volume = min(1, max(0, new))
        volumeIsMineUntil = isLast ? Date().addingTimeInterval(1.5) : .distantFuture
        let sender = volumeSender ?? LatestValueSender { [weak self] percent in
            guard let client = await self?.connection.client else { return }
            try await client.setVolume(percent)
        }
        volumeSender = sender
        let percent = Int((volume * 100).rounded())
        Task { await sender.submit(percent) }
    }

    private func foresee(_ new: Foresight?) {
        foresight = new
        show()
        truth?.cancel()
        guard new != nil else { return }
        truth = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Foresight.patience))
            guard !Task.isCancelled else { return }
            self?.foresight = nil
            self?.show()
        }
    }

    private func order(done: String? = nil, _ request: @escaping @Sendable (BridgeClient) async throws -> Void) {
        let client = connection.client
        Task {
            do {
                try await request(client)
                if let done { banners.show(done, glyph: .music) }
            } catch {
                foresight = nil
                show()
                connection.report(error)
                banners.problem(error)
            }
        }
    }

    private func obey(_ command: RemoteControls.Command) {
        switch command {
        case .play:
            // The headphones are back in the ears.
            sound.resume()
            if song?.isPlaying != true { send(.play) }
        case .pause: send(.pause)
        case .toggle:
            if case .paused = sound.state { obey(.play) } else { send(.toggle) }
        case .next: send(.next)
        case .previous: send(.previous)
        case .seek(let to): seek(to: to)
        }
    }

    // MARK: Sound on the phone

    /// The switches "Ascolta sul telefono" and "Audio sul telefono". Problems are told by a message.
    func listen(_ on: Bool) {
        if on {
            guard connection.isOnline || connection.state == .reconnecting || connection.state == .searching else {
                return banners.problem("Il PC non risponde", "L'audio parte solo quando il PC è collegato.")
            }
            do { try sound.start() } catch {
                PhoneLog.error(.audio, "session", ["error": "\(error)"])
                banners.problem("Il telefono non dà l'audio", "Un'altra app lo sta usando. Riprova tra poco.")
            }
        } else {
            sound.stop()
        }
        soundChanged()
    }

    private func soundChanged() {
        if isListening != watchesForSound {
            watchesForSound = isListening
            if isListening { events.watch(.media) } else { events.unwatch(.media) }
        }
        if isListening { show() } else { remote.hide() }
    }

    func becameActive() { sound.becameActive() }

    // MARK: Equalizer

    func setBand(_ band: Int, to gain: Double) { change { $0.set(band, to: gain) } }
    func choose(_ preset: EqChoice.Preset) { change { $0.preset = preset } }
    func switchEqualizer(_ on: Bool) { change { $0.isOn = on } }

    /// The user's own curve becomes flat again.
    func resetEqualizer() {
        let old = equalizer
        change {
            $0.mine = Array(repeating: 0, count: EqMath.bands.count)
            $0.preset = .mine
        }
        guard old != equalizer else { return }
        banners.show(.init(title: "Equalizzatore azzerato", glyph: .undo, key: "Annulla") { [weak self] in self?.change { $0 = old } })
    }

    private func change(_ edit: (inout EqChoice) -> Void) {
        var new = equalizer
        edit(&new)
        guard new != equalizer else { return }
        equalizer = new
        new.save(defaults)
        applyEqualizer()
    }

    private func applyEqualizer() {
        sound.engine.equalize(equalizer.isOn && !hearsOriginal ? equalizer.gains : Array(repeating: 0, count: EqMath.bands.count))
    }

    /// In version 1 the equalizer was on the PC: its values come here once.
    private func takeOldEqualizer() {
        guard EqChoice.read(defaults) == nil else { return }
        Task {
            guard let old = try? await connection.client.eq(), EqChoice.read(defaults) == nil else { return }
            change { $0 = EqChoice(old) }
            equalizer.save(defaults)
        }
    }
}
