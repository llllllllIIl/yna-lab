import XCTest
@testable import YNALab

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
        XCTAssertEqual(VoiceConsent.parse("No"), false)
        XCTAssertEqual(VoiceConsent.parse("aspetta un attimo"), false)
    }

    func testAmbiguousIsNil() {
        XCTAssertNil(VoiceConsent.parse("sì però no"))
        XCTAssertNil(VoiceConsent.parse("forse sì"))
        XCTAssertNil(VoiceConsent.parse("non lo so"))
        XCTAssertNil(VoiceConsent.parse(""))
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
        let raw = "Fatto! Ho eseguito `Get-Process | Stop-Process -Name chrome` e salvato in C:\\Users\\mario\\note.txt. Dettagli su https://example.com/x\n```powershell\nGet-Process\n```\n**Tutto ok.**"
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
