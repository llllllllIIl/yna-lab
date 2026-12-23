import Foundation

/// The words of a call that are not Claude's: always taken from what is really happening.
enum CallWords {
    static func title(_ kind: CallKind) -> String {
        switch kind {
        case .pc: "Claude sul PC"
        case .phone: "Claude dal telefono"
        case .briefing: "Buongiorno"
        }
    }

    /// The line under the title.
    static func state(_ scene: CallScene) -> String {
        switch scene.state {
        case .connecting: "Mi collego…"
        case .listening: scene.isMuted ? "Microfono spento" : "Ti ascolta"
        case .thinking: "Ci pensa"
        case .working(let activity): activity
        case .speaking: "Parla, tocca il volto per fermarlo"
        case .waiting: "Aspetta la tua risposta"
        case .problem(let text): text
        case .lost: "La chiamata è ferma"
        }
    }

    /// "04:12", and "1:04:12" after an hour.
    static func clock(from start: Date?, to now: Date) -> String {
        guard let start else { return "" }
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        let short = String(format: "%02d:%02d", seconds / 60 % 60, seconds % 60)
        return seconds >= 3600 ? "\(seconds / 3600):\(short)" : short
    }

    /// The same for VoiceOver.
    static func spokenClock(from start: Date?, to now: Date) -> String {
        guard let start else { return "" }
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(Locale(identifier: "it_IT")))
    }

    /// How to answer the approval on screen.
    static func howToAnswer(_ approval: CallScene.Approval, isMuted: Bool) -> String {
        if approval.needsButton { return "Per sicurezza, conferma con il tasto" }
        return isMuted ? "Tocca: il microfono è spento" : "Tocca, oppure rispondi «sì» o «no»"
    }

    /// How an approval ended: what happened, and what it means.
    static func ending(_ outcome: CallScene.Approval.Outcome) -> (title: String, text: String?) {
        switch outcome {
        case .allowed: ("Va bene, lo faccio", nil)
        case .denied: ("Va bene, non lo faccio", nil)
        case .expired: ("Tempo scaduto, non l’ho fatto", "Non è cambiato niente. Se serve ancora, chiedimelo.")
        case .cancelled: ("Annullato, non l’ho fatto", nil)
        }
    }

    /// The card of a chat Claude has read.
    static func chatTitle(_ title: String?) -> String { title.map { "Dalla chat «\($0)»" } ?? "Da una chat del PC" }
}

extension FaceRing.Mood {
    init(_ scene: CallScene) {
        self = switch scene.state {
        case .connecting: .connecting
        case .listening: scene.isMuted ? .muted : .listening
        case .thinking, .working: .thinking
        case .speaking: .speaking
        case .waiting: .waiting
        case .problem, .lost: .problem
        }
    }
}
