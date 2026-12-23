import Foundation

/// A sentence of the user is over when the voice stops and the words stop changing.
struct EndOfTurn {
    private(set) var text = ""
    private(set) var lastVoice: TimeInterval = 0
    private var began: TimeInterval = 0
    private var changed: TimeInterval = 0

    /// Whoever stops after one of these is looking for the next word.
    private static let hanging: Set<String> = ["e", "o", "ma", "che", "di", "a", "da", "in", "con", "per", "su", "il", "lo", "la", "i", "gli", "le", "un", "una", "uno",
        "del", "dello", "della", "dei", "delle", "al", "allo", "alla", "ai", "alle", "nel", "nella", "sul", "sulla", "dal", "dalla", "poi", "quindi", "perche", "se", "come",
        "quando", "cioe", "tipo", "ehm", "uhm", "mmm", "allora"]
    /// Nobody speaks for so long without wanting an answer; a television does.
    private static let longest: TimeInterval = 60

    mutating func heard(_ new: String, at now: TimeInterval) {
        guard new != text else { return }
        if text.isEmpty { began = now }
        text = new
        changed = now
    }

    mutating func voice(at now: TimeInterval) { lastVoice = max(lastVoice, now) }

    mutating func reset() { text = "" }

    func isOver(at now: TimeInterval) -> Bool {
        guard !text.isEmpty else { return false }
        if now - began >= Self.longest { return true }
        let last = VoiceConsent.words(of: text).last ?? ""
        let wait = Self.hanging.contains(last) ? 1.5 : text.hasSuffix(".") || text.hasSuffix("?") || text.hasSuffix("!") ? 0.7 : 0.85
        return now - lastVoice >= wait && now - changed >= min(wait, 0.6)
    }
}
