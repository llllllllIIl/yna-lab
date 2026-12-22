/// A sentence is over when the voice stops and the text stops changing.
struct EndOfTurn {
    private(set) var text = ""
    private var textChanged: TimeInterval = 0
    private var lastVoice: TimeInterval = 0
    private static let hanging: Set<String> = ["e", "o", "ma", "che", "di", "a", "da", "in", "con", "per", "il", "lo", "la",
        "i", "gli", "le", "un", "una", "del", "della", "al", "alla", "nel", "nella", "poi", "quindi", "perché", "se", "come"]

    mutating func heard(_ new: String, at now: TimeInterval) { if new != text { text = new; textChanged = now } }
    mutating func voice(at now: TimeInterval) { lastVoice = now }
    mutating func reset() { text = "" }

    func finished(at now: TimeInterval, answering: Bool) -> Bool {
        guard !text.isEmpty else { return false }
        let last = text.lowercased().split(whereSeparator: { !$0.isLetter }).last.map(String.init) ?? ""
        let wait: TimeInterval = answering ? 0.3 : Self.hanging.contains(last) ? 1.4 : 0.8
        return now - lastVoice >= wait && now - textChanged >= min(wait, 0.5)
    }
}
