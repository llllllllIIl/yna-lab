import Foundation

/// What Claude says while the user waits for something real. Few words, never the same twice in a row, nothing when the answer is quick.
struct WaitingPhrases {
    private var used: [String] = []
    private var lastKind: String?
    private var lastPhrase: TimeInterval = -.infinity

    /// - waiting: how long the user has heard nothing, in seconds.
    /// - kind: what Claude is doing (docs/api.md, activity.kind), nil when it is only thinking.
    mutating func next(waiting: TimeInterval, kind: String?, at now: TimeInterval) -> String? {
        let choices: [String]
        if waiting >= 20 {
            guard now - lastPhrase >= 25 else { return nil }
            choices = ["Ci sto ancora lavorando.", "Ancora un momento.", "Sono qui, ci vuole ancora un po'.", "Non ho finito, resta pure in linea."]
        } else if let kind, kind != lastKind {
            guard waiting >= 1.6, now - lastPhrase >= 8 else { return nil }
            choices = Self.doing[kind] ?? ["Ci sto lavorando.", "Lo faccio subito."]
        } else {
            guard waiting >= 2.4, now - lastPhrase >= 12 else { return nil }
            choices = ["Un attimo.", "Vediamo.", "Ci penso.", "Fammi vedere.", "Dammi un secondo."]
        }
        lastKind = kind
        lastPhrase = now
        return pick(choices)
    }

    /// The user said something new.
    mutating func reset() { lastKind = nil }

    /// The one not heard for the longest time.
    private mutating func pick(_ choices: [String]) -> String {
        let phrase = choices.first { !used.contains($0) } ?? choices.min { used.lastIndex(of: $0)! < used.lastIndex(of: $1)! }!
        used.append(phrase)
        return phrase
    }

    private static let doing: [String: [String]] = [
        "screen": ["Guardo lo schermo.", "Do un'occhiata allo schermo."],
        "phone": ["Guardo il tuo iPhone.", "Do un'occhiata al telefono."],
        "chats": ["Leggo le tue chat.", "Guardo nelle chat."],
        "web": ["Cerco su internet.", "Faccio una ricerca."],
        "files": ["Guardo nei tuoi file.", "Leggo i file."],
        "agenda": ["Guardo l'agenda.", "Controllo gli impegni."],
    ]
}
