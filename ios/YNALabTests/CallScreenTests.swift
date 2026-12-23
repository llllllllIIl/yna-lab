import XCTest
@testable import YNALab

final class CallWordsTests: XCTestCase {
    func testClock() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(CallWords.clock(from: start, to: start.addingTimeInterval(252.9)), "04:12")
        XCTAssertEqual(CallWords.clock(from: start, to: start.addingTimeInterval(3852)), "1:04:12")
        XCTAssertEqual(CallWords.clock(from: start, to: start.addingTimeInterval(-3)), "00:00")
        XCTAssertEqual(CallWords.clock(from: nil, to: start), "")
    }

    func testTheStateIsNeverInvented() {
        var scene = CallScene()
        XCTAssertEqual(CallWords.state(scene), "Mi collego…")
        scene.state = .listening
        XCTAssertEqual(CallWords.state(scene), "Ti ascolta")
        scene.isMuted = true
        XCTAssertEqual(CallWords.state(scene), "Microfono spento")
        XCTAssertEqual(FaceRing.Mood(scene), .muted)
        // With the microphone off Claude can still speak.
        scene.state = .speaking
        XCTAssertEqual(FaceRing.Mood(scene), .speaking)
        scene.state = .working("Lavora su Chrome")
        XCTAssertEqual(CallWords.state(scene), "Lavora su Chrome")
    }

    func testAnApprovalSaysHowItCanBeAnswered() {
        let approval = Self.approval(needsButton: false)
        XCTAssertEqual(CallWords.howToAnswer(approval, isMuted: false), "Tocca, oppure rispondi «sì» o «no»")
        XCTAssertEqual(CallWords.howToAnswer(approval, isMuted: true), "Tocca: il microfono è spento")
        XCTAssertEqual(CallWords.howToAnswer(Self.approval(needsButton: true), isMuted: false), "Per sicurezza, conferma con il tasto")
    }

    func testTheMostUrgentCardWins() {
        var scene = CallScene()
        XCTAssertNil(CallCard(scene, kind: .pc))
        XCTAssertEqual(CallCard(scene, kind: .phone), .phone)
        scene.card = CallScene.ChatCard(chat: "a", images: [])
        XCTAssertEqual(CallCard(scene, kind: .phone)?.id, "a")
        scene.state = .lost("Il PC non risponde")
        XCTAssertEqual(CallCard(scene, kind: .pc), .lost("Il PC non risponde"))
        scene.approval = Self.approval(needsButton: false)
        XCTAssertEqual(CallCard(scene, kind: .pc)?.id, "p")
    }

    private static func approval(needsButton: Bool) -> CallScene.Approval {
        CallScene.Approval(id: "p", question: "Chiudo Steam?", details: nil, needsButton: needsButton, askedAt: .now, expiresAt: .now)
    }
}

final class CallLayoutTests: XCTestCase {
    /// iPhone 15 of the design: 393 × 852 with an island.
    private func room(card: CGFloat = 0, gap: CGFloat = 0, radius: CGFloat = 74, speech: CGFloat = 54) -> CallLayout.Room {
        CallLayout.Room(width: 393, top: 49, bottom: 701, card: card, cardGap: gap, speech: speech, radius: radius)
    }

    func testTheDesignedSizes() {
        let alone = CallLayout(room())
        XCTAssertEqual(alone.picture, 221)
        XCTAssertEqual(alone.radius ?? 0, 74, accuracy: 0.1)
        let approval = CallLayout(room(card: 170, gap: 12, radius: 49, speech: 49))
        XCTAssertEqual(approval.radius ?? 0, 49, accuracy: 0.1)
        XCTAssertTrue(approval.showsHeard && approval.showsSpeech)
        let chat = CallLayout(room(card: 118, gap: 14, radius: 64, speech: 52))
        XCTAssertGreaterThan(chat.radius ?? 0, 58)
        XCTAssertTrue(chat.showsHeard && chat.showsSpeech)
    }

    func testOnTheSmallestPhoneTheApprovalCoversTheCaptions() {
        let small = CallLayout(CallLayout.Room(width: 375, top: 54, bottom: 577, card: 170, cardGap: 12, speech: 47, radius: 49))
        XCTAssertEqual(small.radius ?? 0, 42, accuracy: 2)
        XCTAssertFalse(small.showsSpeech)
        XCTAssertGreaterThanOrEqual(small.picture, 180)
    }

    func testNothingEverGoesUnderTheCard() {
        for height in stride(from: CGFloat(260), through: 900, by: 7) {
            for card in [CGFloat(0), 60, 118, 170, 240] {
                for typing in [false, true] {
                    let room = CallLayout.Room(width: 390, top: 50, bottom: 50 + height, card: card, isTyping: typing, radius: typing ? 49 : 64)
                    let plan = CallLayout(room)
                    var used = plan.picture
                    if let radius = plan.radius { used += plan.ringTop + radius * CallLayout.ringRatio }
                    if plan.showsSpeech { used += CallLayout.captionTop + room.speech + (plan.showsHeard ? room.heard + 4 : 0) }
                    let free = height - (card > 0 ? card + room.cardGap : 0)
                    if free >= 180 { XCTAssertLessThanOrEqual(used, free + 0.5, "\(height) \(card) \(typing)") }
                    if let radius = plan.radius { XCTAssertGreaterThanOrEqual(radius, 41.9) }
                }
            }
        }
    }

    func testWhoWritesReadsTheAnswer() {
        // iPhone SE with the keyboard open.
        let plan = CallLayout(CallLayout.Room(width: 375, top: 54, bottom: 329, isTyping: true, speech: 47, radius: 49))
        XCTAssertTrue(plan.showsSpeech)
        XCTAssertNil(plan.radius)
    }
}

final class CaptionPagerTests: XCTestCase {
    private func split(_ text: String, _ limit: Int) -> [String] { CaptionPager.split(text) { $0.count <= limit } }

    func testShortSentencesStayWhole() {
        XCTAssertEqual(split("Fatto, il PC è libero.", 60), ["Fatto, il PC è libero."])
        XCTAssertEqual(split("", 60), [])
    }

    func testLongSentencesAreCutAtAPause() {
        let pages = split("Ho guardato le tre versioni della villa, quella di notte è la più calda di tutte.", 50)
        XCTAssertEqual(pages, ["Ho guardato le tre versioni della villa,", "quella di notte è la più calda di tutte."])
    }

    func testNothingIsLost() {
        let text = "Uno due tre quattro cinque sei sette otto nove dieci undici dodici tredici quattordici, quindici sedici"
        XCTAssertEqual(split(text, 24).joined(separator: " "), text)
        XCTAssertTrue(split(text, 24).allSatisfy { $0.count <= 24 })
    }

    func testANumberStaysWithItsUnit() {
        XCTAssertEqual(split("Occupano 4,8 GB. Li chiudo?", 14), ["Occupano", "4,8\u{00A0}GB. Li", "chiudo?"])
        XCTAssertEqual(split("Alle 10 e mezza", 60), ["Alle 10 e mezza"])
    }

    func testTheWordBeingSaidIsLitWhole() {
        let page = CaptionPager.place(in: ["Tre programmi fermi"], spoken: 0.5)
        XCTAssertEqual(page.said, "Tre programmi")
        XCTAssertEqual(page.coming, " fermi")
        XCTAssertEqual(CaptionPager.place(in: ["Tre", "quattro"], spoken: 1), CaptionPager.Page(index: 1, said: "quattro", coming: ""))
        XCTAssertEqual(CaptionPager.place(in: ["Tre", "quattro"], spoken: 0).said, "")
        XCTAssertEqual(CaptionPager.place(in: [], spoken: 0.4), CaptionPager.Page())
    }
}

final class ZoomAreaTests: XCTestCase {
    private let size = CGSize(width: 400, height: 225)

    func testThePointUnderTheFingersStays() {
        let point = CGPoint(x: 300, y: 50)
        let area = ZoomArea().zoomed(by: 2, at: point, in: size)
        // Where that point of the picture is drawn now.
        let x = 200 + (point.x - 200) * area.scale + area.offset.width, y = 112.5 + (point.y - 112.5) * area.scale + area.offset.height
        XCTAssertEqual(x, point.x, accuracy: 0.001)
        XCTAssertEqual(y, point.y, accuracy: 0.001)
    }

    func testItNeverLeavesTheBorders() {
        let far = ZoomArea(scale: 2, offset: CGSize(width: 900, height: -900)).settled(in: size)
        XCTAssertEqual(far.offset, CGSize(width: 200, height: -112.5))
        XCTAssertEqual(ZoomArea(scale: 0.8, offset: CGSize(width: 5, height: 5)).settled(in: size), ZoomArea())
        XCTAssertEqual(ZoomArea(scale: 4).zoomed(by: 9, at: .zero, in: size).scale, ZoomArea.largest)
    }
}
