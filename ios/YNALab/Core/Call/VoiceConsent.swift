import Foundation

/// Turns a spoken answer into consent. The whole sentence must be a yes to be a yes: one word more, or a question, and
/// it is unclear (nil), so that "ok ma cosa cancelli" never allows anything. A no is easier: it changes nothing.
enum VoiceConsent {
    /// Judge only what the user said to the end, after a real silence.
    static func parse(_ text: String) -> Bool? {
        let words = Self.words(of: text)
        let pieces = Self.pieces(of: words)
        guard let last = words.last, !pieces.contains(.doubt) else { return nil }
        let first = pieces.first { $0 != .filler }
        let hasYes = pieces.contains(.yes)
        if pieces.contains(.no) {
            if first == .no { return false }
            if hasYes { return stoppers.contains(last) ? false : nil }
            // "Perché non lo chiudi tu?" is not an answer.
            return words.count <= 8 && !isQuestion(text) ? false : nil
        }
        // "Sicuro", "bene", "dai" are a yes only after one, hence the first piece.
        guard first == .yes, words.count <= 8, !pieces.contains(.other), !isQuestion(text), last != "e" else { return nil }
        // "Ma sì" and "ah sì" agree; "ah ok" and "e certo" may mean anything.
        if hesitations.contains(words[0]), words[1] != "si" { return nil }
        return true
    }

    /// Clear already while the user is still talking.
    static func isPlainNo(_ text: String) -> Bool {
        guard let first = words(of: text).first(where: { !fillers.contains($0) }) else { return false }
        return plain.contains(first) && parse(text) == false
    }

    /// "No, prima salva il file": besides the no there is something for Claude.
    static func saysMore(_ text: String) -> Bool {
        let words = Self.words(of: text)
        let small: Set<String> = ["un", "attimo", "momento", "secondo", "po", "cosi", "tutto", "com", "e", "li", "lo", "la"]
        return pieces(of: words).filter { $0 == .other }.count >= 2 && words.filter { !small.contains($0) }.count >= 4
    }

    static func isQuestion(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
    }

    // MARK: Words

    private enum Piece { case yes, no, doubt, afterYes, filler, other }

    static func words(of text: String) -> [String] {
        text.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "it_IT"))
            .split { !$0.isLetter }.map(String.init)
    }

    /// Each word or group of words with its meaning; the longest group wins.
    private static func pieces(of words: [String]) -> [Piece] {
        var pieces: [Piece] = []
        var i = 0
        while i < words.count {
            var best: (piece: Piece, length: Int)?
            for (piece, phrases) in meanings {
                for phrase in phrases where phrase.count > (best?.length ?? 0) && words[i...].starts(with: phrase) {
                    best = (piece, phrase.count)
                }
            }
            // "Ma" is harmless only at the beginning: "sì ma" goes on.
            pieces.append(best?.piece ?? (i == 0 && words[i] == "ma" ? .filler : .other))
            i += best?.length ?? 1
        }
        return pieces
    }

    private static func phrases(_ list: String) -> [[String]] { list.split(separator: "|").map { words(of: String($0)) } }

    private static let meanings: [(Piece, [[String]])] = [
        (.no, phrases("""
            no|nono|non|mai|niente|nega|nego|negato|rifiuta|rifiuto|annulla|ferma|fermo|fermati|stop|aspetta|lascia|lascialo|lasciali|lascia stare|lascia perdere|\
            meglio di no|direi di no|assolutamente no|certo che no|penso di no|neanche per sogno|per niente|non va bene
            """)),
        (.doubt, phrases("non so|non lo so|non saprei|non sono sicuro|non sono sicura|non ho capito|non capisco|forse|magari|boh|dipende")),
        (.yes, phrases("""
            sì|ok|okay|okey|yes|va bene|va benissimo|mi va bene|per me va bene|per me va benissimo|d'accordo|certo|certamente|certo che sì|certo che puoi|perfetto|\
            procedi|vai|vai avanti|fallo|falla|fai|fai così|fai pure|esegui|conferma|confermo|consenti|consento|permetti|autorizzo|te lo permetto|ti do il permesso|\
            puoi farlo|puoi eseguirlo|puoi procedere|assolutamente sì|direi di sì|penso di sì|nessun problema|non c'è problema|non c'è nessun problema
            """)),
        (.afterYes, phrases("puoi|dai|bene|benissimo|sicuro|esatto|giusto")),
        (.filler, phrases("claude|allora|beh|be|eh|ah|e|grazie|per favore|per piacere|per cortesia|pure|subito|adesso|ora|tranquillo|tranquillamente|mmm|mm|mh|uhm|ehm")),
    ]
    private static let fillers: Set<String> = ["claude", "allora", "beh", "be", "eh", "ah", "mmm", "mm", "mh", "uhm", "ehm"]
    private static let hesitations: Set<String> = ["ma", "e", "ah"]
    private static let stoppers: Set<String> = ["aspetta", "fermo", "ferma", "fermati", "stop"]
    private static let plain: Set<String> = ["no", "nono", "aspetta", "ferma", "fermo", "fermati", "stop", "annulla", "nega"]
}
