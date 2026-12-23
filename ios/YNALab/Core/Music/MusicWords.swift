import Foundation

extension MediaState {
    /// What to call it: some players leave the title empty.
    var name: String { [title, album].compactMap(\.self).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "Audio del PC" }

    /// "Costa Nord, Luci basse"
    var byline: String {
        let words = [artist, album].compactMap(\.self).filter { !$0.isEmpty && $0 != name }
        return words.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ")
    }

    var isSpotify: Bool { sourceApp?.localizedCaseInsensitiveContains("spotify") == true }

    /// Position at a moment, from the one the PC gave at `since`. Seconds.
    func position(at date: Date, since: Date) -> TimeInterval {
        let start = Double(positionMs) / 1000, now = start + (isPlaying ? max(0, date.timeIntervalSince(since)) : 0)
        return durationMs > 0 ? min(now, Double(durationMs) / 1000) : now
    }
}

enum MusicWords {
    /// "3:25", "1:02:07"
    static func time(_ seconds: TimeInterval) -> String {
        let all = Int(max(0, seconds.isFinite ? seconds : 0)), h = all / 3600, m = all / 60 % 60, s = all % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// For VoiceOver: "3 minuti e 25 secondi".
    static func spoken(_ seconds: TimeInterval) -> String {
        let all = Int(max(0, seconds.isFinite ? seconds : 0)), m = all / 60, s = all % 60
        let minutes = m == 1 ? "1 minuto" : "\(m) minuti", rest = s == 1 ? "1 secondo" : "\(s) secondi"
        return m == 0 ? rest : s == 0 ? minutes : "\(minutes) e \(rest)"
    }

    /// The line under the title of the page.
    static func status(_ song: MediaState?, mutesAds: Bool, sound: PCSound.State) -> String {
        if let song, song.isAd { return mutesAds ? "Pubblicità, volume di Spotify a zero" : "Pubblicità" }
        let place = switch sound {
        case .off, .paused: "si sente sul PC"
        case .connecting: "collego il telefono…"
        case .playing: "si sente sul telefono"
        case .waiting: "riconnetto il telefono…"
        }
        guard let song else { return sound == .off ? "Niente in riproduzione" : "Audio del PC, \(place)" }
        return "\(song.isSpotify ? "Spotify sul PC" : "Musica del PC"), \(place)"
    }

    /// Under the switch "Ascolta sul telefono".
    static func detail(_ sound: PCSound.State, delay: Double?) -> String? {
        switch sound {
        case .off: nil
        case .connecting: "Collego…"
        case .playing: delay.map { "In ascolto, ritardo \($0.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "it_IT")))) s" } ?? "In ascolto"
        case .waiting: "Riconnetto…"
        case .paused(.app): "In pausa, riprende da solo"
        case .paused(.phone): "In pausa per un'altra app"
        case .paused(.headphones): "In pausa, cuffie scollegate"
        }
    }
}

/// What a command will do, shown at once; the PC has the last word a moment later.
struct Foresight: Equatable {
    var isPlaying: Bool?
    var shuffle: Bool?
    var `repeat`: String?
    /// Milliseconds, and when.
    var position: Int64?
    let at: Date

    /// The PC takes up to a couple of seconds to tell the new state.
    static let patience: TimeInterval = 2.5

    static func of(_ command: MediaCommand, on song: MediaState, since: Date, now: Date) -> Foresight? {
        var new = Foresight(at: now)
        switch command {
        case .play: new.isPlaying = true
        case .pause: new.isPlaying = false
        case .toggle: new.isPlaying = !song.isPlaying
        case .shuffle: new.shuffle = !song.shuffle
        case .repeat: new.repeat = ["off": "list", "list": "track"][song.repeat] ?? "off"
        // What comes next is not known: the page waits for the PC.
        case .next, .previous: return nil
        }
        // The song goes on, or stops, from where it is now.
        if new.isPlaying != nil { new.position = Int64(song.position(at: now, since: since) * 1000) }
        return new
    }

    /// The song as it should be, and the moment of its position.
    func apply(to song: MediaState, since: Date) -> (MediaState, Date) {
        var new = song
        if let isPlaying { new.isPlaying = isPlaying }
        if let shuffle { new.shuffle = shuffle }
        if let `repeat` { new.repeat = `repeat` }
        guard let position else { return (new, since) }
        new.positionMs = position
        return (new, at)
    }

    /// The PC says the same: nothing more to foresee.
    func isTrue(of song: MediaState, since: Date) -> Bool {
        if let isPlaying, isPlaying != song.isPlaying { return false }
        if let shuffle, shuffle != song.shuffle { return false }
        if let `repeat`, `repeat` != song.repeat { return false }
        if position != nil {
            let (mine, when) = apply(to: song, since: since), now = max(since, at)
            return abs(mine.position(at: now, since: when) - song.position(at: now, since: since)) < 2
        }
        return true
    }
}
