enum VoiceConsent {
    static func parse(_ text: String) -> Bool? {
        let words = fold(text).split(whereSeparator: { !$0.isLetter }).map(String.init)
        guard !words.isEmpty else { return nil }
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
        var i = 0, allows = 0, denies = 0, unknown = 0
        var first: Bool?
        while i < words.count {
            if let (kind, length) = longest(at: i, in: words) {
                if first == nil { first = kind }
                if kind { allows += 1 } else { denies += 1 }
                i += length
            } else {
                if !filler.contains(words[i]) { unknown += 1 }
                i += 1
            }
        }
        if denies > 0 {
            if first == false { return false }
            if allows == 0 { return words.count <= 8 ? false : nil }
            return ["no", "aspetta", "fermo", "fermati", "stop"].contains(words.last!) ? false : nil
        }
        return allows > 0 && unknown == 0 && !question && words.count <= 6 ? true : nil
    }

    private static func fold(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "it_IT"))
    }

    private static func longest(at i: Int, in words: [String]) -> (Bool, Int)? {
        var best: (Bool, Int)?
        for (kind, list) in [(false, deny), (true, allow)] {
            for p in list where p.count > (best?.1 ?? 0) && i + p.count <= words.count && Array(words[i..<i + p.count]) == p {
                best = (kind, p.count)
            }
        }
        return best
    }

    private static func phrases(_ s: String) -> [[String]] { s.split(separator: "|").map { $0.split(separator: " ").map(String.init) } }
    private static let allow = phrases("si|ok|okay|va bene|va benissimo|d accordo|certo|certamente|sicuro|perfetto|procedi|vai|vai avanti|fallo|fai|fai cosi|esatto|giusto|conferma|confermo|consenti|consento|permetti|autorizzo|puoi|puoi farlo|benissimo|bene|assolutamente si|certo che si|direi di si|penso di si|yes|apri|aprilo|dai")
    private static let deny = phrases("no|non farlo|non lo fare|non voglio|non adesso|non ora|nega|negato|rifiuta|annulla|fermo|fermati|stop|aspetta|lascia stare|lascia perdere|meglio di no|direi di no|assolutamente no|certo che no|niente|non toccare niente|non procedere|non consentire|per niente")
    private static let filler: Set<String> = ["claude", "allora", "beh", "eh", "ah", "dai", "grazie", "per", "favore", "pure", "subito", "adesso", "ora", "cortesia", "tranquillo", "tranquillamente", "e", "ma"]
}
