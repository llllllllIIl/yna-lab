import Foundation

/// Turns a spoken answer into consent. Only an answer that is all yes allows; a clear no denies;
/// questions and anything mixed are nil (ask again).
enum VoiceConsent {
    private static let yes: Set<String> = ["sì", "si", "ok", "okay", "vai", "certo", "procedi", "fallo", "esatto", "conferma", "confermo", "yes"]
    /// Fine next to a yes ("sì, vai pure"), not a yes alone: "sicuro" can be "are you sure?" without its question mark.
    private static let extra: Set<String> = ["pure", "grazie", "va", "bene", "dai", "fai", "puoi", "sicuro"]
    private static let no: Set<String> = ["no", "aspetta", "fermo", "fermati", "annulla", "stop", "non", "niente", "lascia"]

    static func parse(_ text: String) -> Bool? {
        // A question is not an answer: "Sei sicuro?", "Cosa si apre?".
        if text.contains("?") { return nil }
        let words = text.lowercased()
            .folding(options: [.diacriticInsensitive], locale: Locale(identifier: "it_IT"))
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        let folded = { (s: String) in s.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "it_IT")) }
        let saysYes = words.contains { w in yes.contains { folded($0) == w } }
        let saysNo = words.contains { w in no.contains { folded($0) == w } }
        // Every word must belong to the yes: "cosa si apre" contains "si" but means something else.
        let wholeYes = words.allSatisfy { w in yes.contains { folded($0) == w } || extra.contains(w) }
        // "non so" / "non lo so" is "I don't know", not a no.
        let joined = " " + words.joined(separator: " ") + " "
        if joined.contains(" non so ") || joined.contains(" non lo so ") { return nil }
        switch (saysYes, saysNo) {
        case (true, false): return wholeYes ? true : nil
        case (false, true): return false
        default: return nil
        }
    }
}
