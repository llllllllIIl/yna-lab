import Foundation

/// Everything a call shows, in one value: the engine writes it, the screens only read it.
struct CallScene: Equatable {
    enum State: Equatable {
        case connecting
        case listening
        case thinking
        /// Claude is busy with something: "Lavora su Chrome", "Leggo le tue chat".
        case working(String)
        case speaking
        /// Claude asked something and waits for the user.
        case waiting
        /// It is trying to put it right by itself: "Ho perso il PC, riprovo".
        case problem(String)
        /// It cannot go on alone: "Riprova" or "Riattacca".
        case lost(String)
    }

    /// Something Claude may do only with the user's permission.
    struct Approval: Equatable, Identifiable {
        enum Outcome: Equatable { case allowed, denied, expired, cancelled }

        let id: String
        /// Written to be read aloud: "Chiudo Discord, Steam ed Edge?"
        let question: String
        /// The command itself, for who wants to read it.
        let details: String?
        /// A spoken yes is not enough for this one.
        let needsButton: Bool
        let askedAt: Date
        let expiresAt: Date
        /// What the user answered, before the PC confirms it: the buttons are already used.
        var answer: Bool?
        /// How it ended; the card stays a few seconds more to say it.
        var outcome: Outcome?
    }

    /// What Claude looks at while it speaks.
    enum Sight: Equatable {
        case none
        /// A monitor of the PC.
        case pc(Int)
        /// The iPhone's own screen, recorded by iOS.
        case phone
        case camera
    }

    /// A chat of the PC that Claude has just read, with the pictures to look at.
    struct ChatCard: Equatable {
        let chat: String
        var images: [String]
    }

    struct Line: Equatable, Identifiable {
        let id: String
        let isUser: Bool
        var text: String
    }

    var state = State.connecting
    var isMuted = false
    /// When Claude answered the call; nil while connecting.
    var startedAt: Date?
    /// The user's words, also while they are being said.
    var heard = ""
    /// The sentence Claude is saying, and how much of it was already said (0…1).
    var caption = ""
    var spoken = 1.0
    /// The whole conversation, oldest first.
    var lines: [Line] = []
    var approval: Approval?
    var card: ChatCard?
    var sight = Sight.none
    /// Pictures of the iPhone really reach Claude.
    var isPhoneSeen = false
    /// The voice comes out of headphones or a car, not of the phone.
    var isOnHeadphones = false
}

/// How loud the voices are at this instant, 0…1. Read at every frame by what moves with them;
/// not observable on purpose, so that only the face is drawn sixty times a second.
@MainActor
final class CallMeter {
    var claude: () -> Double = { 0 }
    var user: () -> Double = { 0 }
}
