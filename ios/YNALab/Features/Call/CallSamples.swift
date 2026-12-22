import Foundation

/// Moments of a call for the automatic pictures, where nobody speaks: `-open call/pc -step approval`.
/// On an iPhone everything here answers nil.
enum CallSamples {
    /// What the screen does by itself when it opens.
    enum Start { case keyboard, chats, conversation, declined, reduced, covered }

    static var start: Start? {
        switch LaunchOptions.step {
        case "keyboard", "keyboard-approval": .keyboard
        case "chats-sheet": .chats
        case "conversation": .conversation
        case "phone-declined": .declined
        case "bar", "bar-thinking", "bar-muted": .reduced
        case "chip": .covered
        default: nil
        }
    }

    static var showsDetails: Bool { LaunchOptions.step == "approval-details" }

    /// The face at a chosen instant, instead of the one of the moment.
    static var pose: FacePose? {
        switch LaunchOptions.step {
        case "chat-card", "chat-card-many": FacePose(opening: 0.55)
        case "speaking": FacePose(opening: 0.35, shape: 0.4)
        default: nil
        }
    }

    @MainActor
    static func scene(_ name: String?) -> CallScene? {
        guard let name else { return nil }
        var scene = CallScene()
        scene.sight = .pc(0)
        scene.startedAt = Now.date.addingTimeInterval(-252)
        scene.heard = "Il PC è lento, chiudi quello che non serve."
        scene.caption = "Tre programmi fermi occupano 4,8 GB. Li chiudo?"
        scene.lines = conversation
        switch name {
        case "connecting":
            scene = CallScene()
            scene.sight = .pc(0)
        case "listening", "conversation", "faces", "faces-photo":
            scene.state = .listening
            scene.caption = "Fatto, adesso il PC è più libero. Vuoi altro?"
        case "thinking":
            scene.state = .thinking
            scene.heard = "Cosa ha fatto la chat Rendering?"
            scene.caption = ""
        case "working", "bar", "chip":
            scene.state = .working("Lavora su Chrome")
        case "speaking", "speaking-photo", "chats-sheet":
            scene.state = .speaking
            scene.caption = "Ho guardato le tre versioni della villa: quella con l’ora blu fa risaltare di più le vetrate, quella di notte è più calda."
            scene.spoken = 0.32
        case "approval", "approval-photo", "keyboard-approval", "approval-details":
            scene.state = .waiting
            scene.spoken = 0.76
            scene.approval = approval("Chiudo Chrome, Steam e Discord?", details: "Stop-Process -Name chrome, steam, discord")
        case "approval-long":
            scene.state = .waiting
            scene.caption = "Ho trovato 214 file doppi nella cartella Video, posso spostarli?"
            scene.approval = approval("Sposto nel cestino i 214 file doppi della cartella Video, lasciando sempre la copia più recente di ognuno?",
                                      details: "Get-ChildItem Video -Recurse -File | Group-Object Length, Name | Where-Object Count -gt 1 | ForEach-Object { $_.Group | Sort-Object LastWriteTime | Select-Object -SkipLast 1 | Remove-ItemSafely }")
        case "approval-button":
            scene.state = .waiting
            scene.heard = "Svuota il cestino"
            scene.caption = "Nel cestino ci sono 12 GB. Lo svuoto?"
            scene.approval = approval("Svuoto il cestino?", details: "Clear-RecycleBin -Force", needsButton: true, left: 14)
        case "expired":
            scene.state = .listening
            scene.approval = approval("Chiudo Chrome, Steam e Discord?", details: nil)
            scene.approval?.outcome = .expired
        case "allowed":
            scene.state = .working("Chiude i programmi")
            scene.approval = approval("Chiudo Chrome, Steam e Discord?", details: nil)
            scene.approval?.outcome = .allowed
        case "chat-card", "chat-card-many":
            scene.state = .speaking
            scene.startedAt = Now.date.addingTimeInterval(-395)
            scene.sight = .pc(1)
            scene.heard = "Cosa ha fatto la chat Rendering?"
            scene.caption = "Tre versioni della villa. Nell’ora blu si vedono meglio le vetrate."
            scene.card = CallScene.ChatCard(chat: chatId, images: name == "chat-card" ? ["12", "13", "14"] : ["12", "13", "14", "12", "13"])
        case "muted", "bar-muted":
            scene.state = .listening
            scene.isMuted = true
        case "problem":
            scene.state = .problem("Ho perso il PC, riprovo")
        case "lost":
            scene.state = .lost("Il PC non risponde da 30 secondi")
        case "keyboard":
            scene.state = .listening
            scene.caption = "Certo, scrivi pure: ti rispondo a voce, piano."
        case "phone", "phone-declined", "phone-waiting", "phone-seen", "phone-camera":
            scene.state = .listening
            scene.startedAt = Now.date.addingTimeInterval(-18)
            scene.heard = "Non trovo le foto dell’anno scorso"
            scene.caption = "Ci penso io. Fammi vedere lo schermo e ti dico dove toccare."
            scene.sight = name == "phone-camera" ? .camera : name == "phone" || name == "phone-declined" ? .none : .phone
            scene.isPhoneSeen = name == "phone-seen"
        case "briefing":
            scene.state = .speaking
            scene.startedAt = Now.date.addingTimeInterval(-9)
            scene.heard = ""
            scene.caption = "Buongiorno. Oggi hai quattro impegni, il primo è alle dieci e mezza."
            scene.spoken = 0.6
        default: return nil
        }
        return scene
    }

    /// The rendering chat of the pretend PC.
    private static let chatId = "00000000-0000-4000-8000-000000000000"

    private static func approval(_ question: String, details: String?, needsButton: Bool = false, left: Double = 90) -> CallScene.Approval {
        CallScene.Approval(id: "p1", question: question, details: details, needsButton: needsButton,
                           askedAt: Now.date.addingTimeInterval(left - 120), expiresAt: Now.date.addingTimeInterval(left))
    }

    private static let conversation: [CallScene.Line] = [
        CallScene.Line(id: "1", isUser: true, text: "Ciao, il computer è lentissimo oggi."),
        CallScene.Line(id: "2", isUser: false, text: "Guardo subito cosa sta succedendo."),
        CallScene.Line(id: "3", isUser: false, text: "La memoria è quasi piena: il rendering ne usa più di nove giga, e ci sono tre programmi aperti che non stai usando."),
        CallScene.Line(id: "4", isUser: true, text: "Il PC è lento, chiudi quello che non serve."),
        CallScene.Line(id: "5", isUser: false, text: "Tre programmi fermi occupano 4,8 GB. Li chiudo?"),
        CallScene.Line(id: "6", isUser: true, text: "Sì, ma lascia aperto il rendering."),
        CallScene.Line(id: "7", isUser: false, text: "Fatto, adesso il PC è più libero. Vuoi altro?"),
    ]

    /// A voice that nobody is speaking, for the ring: syllables, words and pauses.
    static func murmur(at time: Double) -> Double {
        let syllables: Double = 0.5 + 0.5 * sin(time * 2 * .pi * 4.3 + 1.6 * sin(time * 2.1))
        let words: Double = 0.5 + 0.5 * sin(time * 2 * .pi * 0.7)
        return min(1, max(0, 0.15 + 0.85 * syllables * (0.35 + 0.65 * words)))
    }
}
