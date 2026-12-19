import Foundation

/// Turns a spoken answer into consent. Only a clear yes allows; a clear no denies; anything mixed is nil (ask again).
enum VoiceConsent {
    private static let yes: Set<String> = ["sì", "si", "ok", "okay", "vai", "certo", "procedi", "fallo", "esatto", "sicuro", "conferma", "confermo", "yes"]
    private static let no: Set<String> = ["no", "aspetta", "fermo", "fermati", "annulla", "stop", "non", "niente", "lascia"]

    static func parse(_ text: String) -> Bool? {
        let words = text.lowercased()
            .folding(options: [.diacriticInsensitive], locale: Locale(identifier: "it_IT"))
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        let folded = { (s: String) in s.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "it_IT")) }
        let saysYes = words.contains { w in yes.contains { folded($0) == w } }
        let saysNo = words.contains { w in no.contains { folded($0) == w } }
        let hedges = words.contains("pero") || words.contains("forse") || words.contains("magari")
        // "non so" / "non lo so" is "I don't know", not a no.
        let joined = " " + words.joined(separator: " ") + " "
        if joined.contains(" non so ") || joined.contains(" non lo so ") { return nil }
        switch (saysYes, saysNo) {
        case (true, false): return hedges ? nil : true
        case (false, true): return false
        default: return nil
        }
    }
}
