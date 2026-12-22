import XCTest
@testable import YNALab

final class ThemeTests: XCTestCase {
    func testNeonBlue() {
        let ui = UIColor(Theme.neon)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertEqual(r, 0x22 / 255.0, accuracy: 0.01)
        XCTAssertEqual(g, 0xB8 / 255.0, accuracy: 0.01)
        XCTAssertEqual(b, 1, accuracy: 0.01)
    }
}

final class SwipeDeckTests: XCTestCase {
    func testSwipeUndoAndTrash() {
        var deck = SwipeDeck(ids: ["a", "b", "c", "d"], alreadyKept: ["b"])
        XCTAssertEqual(deck.current, "a")
        XCTAssertEqual(deck.remaining, 3)

        deck.swipe(.delete)
        XCTAssertEqual(deck.current, "c")
        XCTAssertEqual(deck.trash, ["a"])
        deck.swipe(.keep)
        XCTAssertTrue(deck.kept.contains("c"))

        deck.undo()
        XCTAssertEqual(deck.current, "c")
        XCTAssertFalse(deck.kept.contains("c"))
        deck.undo()
        XCTAssertEqual(deck.current, "a")
        XCTAssertTrue(deck.trash.isEmpty)
        XCTAssertFalse(deck.canUndo)
    }

    func testEndOfDeck() {
        var deck = SwipeDeck(ids: ["a"])
        deck.swipe(.delete)
        XCTAssertNil(deck.current)
        XCTAssertEqual(deck.remaining, 0)
        deck.swipe(.keep) // no-op
        XCTAssertEqual(deck.trash, ["a"])
        deck.clearTrash()
        XCTAssertTrue(deck.trash.isEmpty)
    }
}

final class AvatarGeometryTests: XCTestCase {
    func testMouthInsideSquareCrop() {
        // 1000×1500 portrait, face box in the middle (Vision: normalized, origin bottom-left).
        let face = CGRect(x: 0.3, y: 0.4, width: 0.4, height: 0.3)
        let lips = [CGPoint(x: 0.35, y: 0.25), CGPoint(x: 0.65, y: 0.25), CGPoint(x: 0.5, y: 0.2), CGPoint(x: 0.5, y: 0.3)]
        let (crop, g) = AvatarGeometry.compute(imageSize: CGSize(width: 1000, height: 1500), faceBox: face, lips: lips)!

        XCTAssertEqual(crop.width, crop.height, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(crop.minX, 0)
        XCTAssertLessThanOrEqual(crop.maxY, 1500)
        XCTAssertEqual(g.mouthCenter.x, 0.5, accuracy: 0.05)
        XCTAssertGreaterThan(g.mouthCenter.y, 0.5)   // mouth is below the middle of the crop
        XCTAssertGreaterThan(g.chinY, g.mouthCenter.y)
        XCTAssertGreaterThan(g.mouthWidth, 0)
    }
}

final class AgendaTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }()

    private func at(_ day: Int, _ h: Int, _ m: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }

    func testItemsOfTheDaySorted() {
        let all = [AgendaEntry(title: "B", start: at(19, 15, 0), end: at(19, 16, 0)),
                   AgendaEntry(title: "Domani", start: at(20, 9, 0), end: at(20, 10, 0)),
                   AgendaEntry(title: "A", start: at(19, 8, 30), end: at(19, 9, 0))]
        XCTAssertEqual(AgendaQueries.items(on: at(19, 12, 0), from: all, calendar: cal).map(\.title), ["A", "B"])
    }

    func testBriefingText() {
        let all = [AgendaEntry(title: "Briefing", start: at(19, 8, 30), end: at(19, 9, 0)),
                   AgendaEntry(title: "Palestra", start: at(19, 18, 0), end: at(19, 19, 30), priority: true),
                   AgendaEntry(title: "Fatto", start: at(19, 7, 0), end: at(19, 7, 30), done: true)]
        XCTAssertEqual(AgendaQueries.briefingText(for: at(19, 7, 0), from: all, calendar: cal),
                       "Buongiorno! Oggi hai 2 impegni. Alle 8 e 30, Briefing. Alle 18, Palestra, importante.")
        XCTAssertEqual(AgendaQueries.briefingText(for: at(21, 7, 0), from: all, calendar: cal),
                       "Buongiorno! Oggi non hai impegni in agenda.")
    }
}

final class AlarmMathTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }()

    // 2026-12-19 is a Saturday.
    private func at(_ day: Int, _ h: Int, _ m: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }

    func testOnceLaterTodayOrTomorrow() {
        XCTAssertEqual(AlarmMath.nextOccurrence(hour: 20, minute: 0, weekdays: [], after: at(19, 19, 0), calendar: cal), at(19, 20, 0))
        XCTAssertEqual(AlarmMath.nextOccurrence(hour: 7, minute: 30, weekdays: [], after: at(19, 19, 0), calendar: cal), at(20, 7, 30))
    }

    func testWeekdaysSkipToMonday() {
        XCTAssertEqual(AlarmMath.nextOccurrence(hour: 7, minute: 0, weekdays: [2, 3, 4, 5, 6], after: at(19, 6, 0), calendar: cal), at(21, 7, 0))
    }

    func testDescriptions() {
        XCTAssertEqual(AlarmMath.describe(weekdays: []), "Una volta")
        XCTAssertEqual(AlarmMath.describe(weekdays: [2, 3, 4, 5, 6]), "Giorni feriali")
        XCTAssertEqual(AlarmMath.describe(weekdays: [1, 7]), "Weekend")
        XCTAssertEqual(AlarmMath.describe(weekdays: [2, 4]), "Lun Mer")
    }
}

final class PlayerStateTests: XCTestCase {
    func testResumesAfterInterruptionWhenAllowed() {
        var s = PlayerState()
        XCTAssertEqual(s.handle(.userPlay), .start)
        XCTAssertEqual(s.handle(.interruptionBegan), PlayerState.Action.none)
        XCTAssertEqual(s.handle(.interruptionEnded(shouldResume: true)), .restart)
        XCTAssertEqual(s.mode, .playing)
    }

    func testStaysStoppedAfterUserStop() {
        var s = PlayerState()
        _ = s.handle(.userPlay)
        XCTAssertEqual(s.handle(.userStop), .stop)
        XCTAssertEqual(s.handle(.interruptionEnded(shouldResume: true)), PlayerState.Action.none)
        XCTAssertEqual(s.handle(.streamFailed), PlayerState.Action.none)
    }

    func testRestartsAfterStreamFailure() {
        var s = PlayerState()
        _ = s.handle(.userPlay)
        XCTAssertEqual(s.handle(.streamFailed), .restart)
    }
}

final class TouchMapperTests: XCTestCase {
    func testLetterboxedPicture() {
        // 1920×1080 picture in a 400×400 view: 400×225 band in the middle (y 87.5…312.5).
        let size = CGSize(width: 400, height: 400), img = CGSize(width: 1920, height: 1080)
        XCTAssertNil(TouchMapper.normalized(point: CGPoint(x: 200, y: 50), container: size, imageSize: img))
        let p = TouchMapper.normalized(point: CGPoint(x: 200, y: 200), container: size, imageSize: img)!
        XCTAssertEqual(p.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(p.y, 0.5, accuracy: 0.001)
    }

    func testZoomedCentre() {
        let size = CGSize(width: 400, height: 225), img = CGSize(width: 1920, height: 1080)
        let p = TouchMapper.normalized(point: CGPoint(x: 300, y: 112.5), container: size, imageSize: img, zoom: 2)!
        XCTAssertEqual(p.x, 0.625, accuracy: 0.001)
    }
}

final class VoiceConsentTests: XCTestCase {
    func testClearAnswers() {
        XCTAssertEqual(VoiceConsent.parse("Sì"), true)
        XCTAssertEqual(VoiceConsent.parse("si vai pure"), true)
        XCTAssertEqual(VoiceConsent.parse("ok procedi"), true)
        XCTAssertEqual(VoiceConsent.parse("Sì, procedi."), true)
        XCTAssertEqual(VoiceConsent.parse("Conferma"), true)
        XCTAssertEqual(VoiceConsent.parse("Sì, sicuro, grazie"), true)
        XCTAssertEqual(VoiceConsent.parse("No"), false)
        XCTAssertEqual(VoiceConsent.parse("aspetta un attimo"), false)
        XCTAssertEqual(VoiceConsent.parse("No, lascia stare"), false)
    }

    func testQuestionsAreNotAnswers() {
        XCTAssertNil(VoiceConsent.parse("Sei sicuro?"))
        XCTAssertNil(VoiceConsent.parse("Cosa si apre?"))
        XCTAssertNil(VoiceConsent.parse("Sicuro?"))
        XCTAssertNil(VoiceConsent.parse("Ok?"))
        XCTAssertNil(VoiceConsent.parse("Perché no?"))
        // Speech recognition may miss the question mark.
        XCTAssertNil(VoiceConsent.parse("sei sicuro"))
        XCTAssertNil(VoiceConsent.parse("cosa si apre"))
        XCTAssertNil(VoiceConsent.parse("sicuro"))
    }

    func testYesInsideASentenceIsNil() {
        XCTAssertNil(VoiceConsent.parse("si apre anche la posta"))
        XCTAssertNil(VoiceConsent.parse("ok ma prima dimmi cosa fai"))
        XCTAssertNil(VoiceConsent.parse("vai a vedere il meteo"))
    }

    func testAmbiguousIsNil() {
        XCTAssertNil(VoiceConsent.parse("sì però no"))
        XCTAssertNil(VoiceConsent.parse("forse sì"))
        XCTAssertNil(VoiceConsent.parse("non lo so"))
        XCTAssertNil(VoiceConsent.parse(""))
    }
}

final class ChatEventTests: XCTestCase {
    func testDecodesBridgeMessages() {
        XCTAssertEqual(ChatEvent.decode(#"{"type":"started","sessionId":"s1"}"#), .started(sessionId: "s1"))
        XCTAssertEqual(ChatEvent.decode(#"{"type":"permission_request","id":"p","toolName":"mcp__ynalab__click","summary":"Clic sinistro a 1,2 sullo schermo 0"}"#),
                       .permission(id: "p", tool: "mcp__ynalab__click", summary: "Clic sinistro a 1,2 sullo schermo 0"))
        XCTAssertEqual(ChatEvent.decode(#"{"type":"done","sessionId":"s1","isError":false}"#), .done(sessionId: "s1", isError: false))
        XCTAssertNil(ChatEvent.decode("boh"))
    }
}

final class BridgeModelTests: XCTestCase {
    func testDecodesApiExamples() throws {
        let status = try JSONDecoder().decode(PCStatus.self, from: Data(#"{"hostname":"PC","cpu":25.5,"ram":82,"gpu":null,"streaming":false,"shutdownAt":null}"#.utf8))
        XCTAssertNil(status.gpu)
        let media = try JSONDecoder().decode(MediaState.self, from: Data(#"{"title":"Midnight Drive","artist":"Night Owls","album":"","durationMs":225000,"positionMs":134000,"isPlaying":true,"shuffle":false,"repeat":"off","sourceApp":"Spotify.exe","hasArtwork":true,"isAd":false}"#.utf8))
        XCTAssertEqual(media.positionMs, 134000)
        let screens = try JSONDecoder().decode([ScreenInfo].self, from: Data(#"[{"index":0,"name":"Schermo principale","x":0,"y":0,"width":1920,"height":1080,"primary":true}]"#.utf8))
        XCTAssertEqual(screens.first?.width, 1920)
    }

    func testWebSocketUrlCarriesToken() {
        let c = BridgeClient(host: "192.168.1.20", token: "abc")
        XCTAssertEqual(c.webSocketURL("/ws/screen", query: [URLQueryItem(name: "screen", value: "1")]).absoluteString,
                       "ws://192.168.1.20:8765/ws/screen?screen=1&token=abc")
    }
}

/// Fakes for the call flow.
final class FakeChat: CallChat {
    var onEvent: ((ChatEvent) -> Void)?
    var sent: [String] = []
    var responses: [(String, Bool)] = []
    func connect() {}
    func send(text: String, mode: String, screen: Int, sessionId: String?, agenda: [[String: Any]]) { sent.append(text) }
    func respond(permissionId: String, allow: Bool) { responses.append((permissionId, allow)) }
    func stop() {}
    func disconnect() {}
}

final class FakeSpeaker: CallSpeaker {
    var said: [String] = []
    func speak(_ text: String, completion: @escaping () -> Void) { said.append(text); completion() }
    func stopSpeaking() {}
}

final class FakeListener: CallListener {
    var starts = 0
    func start(onUtterance: @escaping (String) -> Void) { starts += 1 }
    func stop() {}
}

@MainActor
final class CallControllerTests: XCTestCase {
    func testAskPermissionByVoice() {
        let chat = FakeChat(), speaker = FakeSpeaker(), listener = FakeListener()
        let call = CallController(mode: "call-pc", chat: chat, speaker: speaker, listener: listener)
        call.start(greeting: "Ciao")
        XCTAssertEqual(call.phase, .listening)

        call.heard("apri il blocco note")
        XCTAssertEqual(chat.sent, ["apri il blocco note"])
        XCTAssertEqual(call.phase, .thinking)

        call.handle(.text("Lo apro."))
        call.handle(.permission(id: "p1", tool: "mcp__ynalab__key", summary: "Premere win+r"))
        XCTAssertEqual(speaker.said.suffix(2), ["Lo apro.", "Posso premere dei tasti sul PC?"])

        call.heard("sì")
        XCTAssertEqual(chat.responses.first?.0, "p1")
        XCTAssertEqual(chat.responses.first?.1, true)
    }

    func testAmbiguousTwiceMeansNo() {
        let chat = FakeChat()
        let call = CallController(mode: "call-pc", chat: chat, speaker: FakeSpeaker(), listener: FakeListener())
        call.start(greeting: "Ciao")
        call.heard("clicca")
        call.handle(.permission(id: "p", tool: "t", summary: "Clic"))
        call.heard("boh")
        XCTAssertTrue(chat.responses.isEmpty)
        call.heard("mah")
        XCTAssertEqual(chat.responses.first?.1, false)
    }

    func testQuestionDoesNotGrantPermission() {
        let chat = FakeChat()
        let call = CallController(mode: "call-pc", chat: chat, speaker: FakeSpeaker(), listener: FakeListener())
        call.start(greeting: "Ciao")
        call.heard("clicca")
        call.handle(.permission(id: "p", tool: "t", summary: "Clic"))
        call.heard("Sei sicuro?")
        XCTAssertTrue(chat.responses.isEmpty)
        call.heard("Sì, procedi")
        XCTAssertEqual(chat.responses.first?.1, true)
    }
}

final class TrackpadMathTests: XCTestCase {
    func testSlowMoveFollowsTheFinger() {
        let d = TrackpadMath.cursorDelta(fingerDelta: CGSize(width: 2, height: 0), pixelsPerPoint: 3, rotated: false, sensitivity: 1)
        XCTAssertGreaterThan(d.dx, 5)
        XCTAssertEqual(d.dy, 0)
    }

    func testRotatedPictureSwapsAxes() {
        // Picture turned 90° clockwise: moving the finger down moves the cursor right.
        let d = TrackpadMath.cursorDelta(fingerDelta: CGSize(width: 0, height: 4), pixelsPerPoint: 1, rotated: true, sensitivity: 1)
        XCTAssertGreaterThan(d.dx, 0)
        XCTAssertEqual(d.dy, 0)
    }

    func testFastMoveAccelerates() {
        let slow = TrackpadMath.cursorDelta(fingerDelta: CGSize(width: 2, height: 0), pixelsPerPoint: 1, rotated: false, sensitivity: 1)
        let fast = TrackpadMath.cursorDelta(fingerDelta: CGSize(width: 40, height: 0), pixelsPerPoint: 1, rotated: false, sensitivity: 1)
        XCTAssertGreaterThan(Double(fast.dx) / 40, Double(slow.dx) / 2)
    }
}

final class SpeechTextTests: XCTestCase {
    func testDropsCodePathsAndLinks() {
        let raw = "Fatto! Ho eseguito `Get-Process | Stop-Process -Name chrome` e salvato in C:\\Users\\Luca\\note.txt. Dettagli su https://example.com/x\n```powershell\nGet-Process\n```\n**Tutto ok.**"
        XCTAssertEqual(SpeechText.clean(raw), "Fatto! Ho eseguito e salvato in Dettagli su Tutto ok.")
    }

    func testPlainSentenceIsUntouched() {
        XCTAssertEqual(SpeechText.clean("Chiudo Chrome e Discord, lascio aperto Claude."), "Chiudo Chrome e Discord, lascio aperto Claude.")
    }

    func testPermissionQuestionsAreInPlainWords() {
        XCTAssertEqual(SpeechText.permissionQuestion(tool: "PowerShell"), "Posso eseguire un comando sul PC?")
        XCTAssertEqual(SpeechText.permissionQuestion(tool: "mcp__ynalab__click"), "Posso cliccare sullo schermo?")
        XCTAssertEqual(SpeechText.permissionQuestion(tool: "qualcosa"), "Posso procedere?")
    }
}
