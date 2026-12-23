import XCTest
@testable import YNALab

/// A call without sound and network, with a clock moved by hand.
private struct Rehearsal {
    var machine: CallMachine
    var now: TimeInterval = 100
    var effects: [CallMachine.Effect] = []

    init(_ kind: CallKind = .pc, chat: String? = nil, ready: Bool = true) {
        var count = 0
        machine = CallMachine(kind: kind, chat: chat, at: now) {
            count += 1
            return "id\(count)"
        }
        guard ready else { return }
        pc(.ready(resumed: false, running: false, approvals: []))
        if kind != .briefing, chat == nil { hear("phone-1") }
        effects = []
    }

    mutating func happens(_ event: CallMachine.Event) { effects += machine.handle(event, at: now) }
    mutating func pc(_ message: FromPC) { happens(.fromPC(message)) }

    /// Time goes by, with its ticks.
    mutating func pass(_ seconds: Double) {
        let end = now + seconds
        while now < end {
            now += 0.05
            happens(.tick)
        }
    }

    /// The voice says a sentence from its beginning to its end.
    mutating func hear(_ id: String) {
        happens(.saying(id))
        now += 1
        happens(.finished(id))
    }

    /// The user says something, word after word, and then is silent.
    mutating func user(_ text: String) {
        var words = ""
        for word in text.split(separator: " ") {
            words += words.isEmpty ? String(word) : " \(word)"
            happens(.voice)
            happens(.words(words))
            pass(0.2)
        }
        pass(0.8)
        happens(.sentence(text))
    }

    /// What was sent to the PC as something the user said.
    var said: [String] { effects.compactMap { if case .say(_, let text, _) = $0 { text } else { nil } } }
    var sent: [ToPC] { effects.compactMap { if case .send(let message) = $0 { message } else { nil } } }
    var spoken: [CallMachine.Spoken] { effects.compactMap { if case .speak(let sentence) = $0 { sentence } else { nil } } }
    var isOver: Bool { effects.contains { if case .end = $0 { true } else { false } } }

    static func question(_ id: String = "q1", risk: Bool = false, seconds: Double = 120) -> FromPC {
        .question(.init(id: id, sentence: "s-\(id)", question: "Chiudo Discord e Steam?", details: nil, isHighRisk: risk, expiresAt: Date().addingTimeInterval(seconds)))
    }
}

final class CallMachineTests: XCTestCase {
    // MARK: The conversation

    func testAWholeExchange() {
        var call = Rehearsal()
        XCTAssertEqual(call.machine.scene.state, .listening)
        XCTAssertEqual(call.machine.ear, .open)
        call.user("il PC è lento")
        XCTAssertEqual(call.said, ["il PC è lento"])
        XCTAssertEqual(call.machine.scene.state, .thinking)
        call.pc(.heard("id1"))
        call.pc(.activity(kind: "screen", text: "Guardo lo schermo"))
        call.pass(0.1)
        XCTAssertEqual(call.machine.scene.state, .working("Guardo lo schermo"))
        call.pc(.sentence(id: "s1", text: "Discord usa **troppa** memoria."))
        call.happens(.saying("s1"))
        XCTAssertEqual(call.machine.scene.state, .speaking)
        XCTAssertEqual(call.machine.scene.caption, "Discord usa troppa memoria.")
        XCTAssertEqual(call.machine.ear, .overClaude)
        call.pc(.turnEnd(.done, error: nil, text: nil))
        XCTAssertEqual(call.machine.scene.state, .speaking, "the turn is over but the voice is not")
        call.happens(.finished("s1"))
        XCTAssertEqual(call.machine.scene.state, .listening)
        XCTAssertEqual(call.machine.scene.lines.map(\.isUser), [true, false])
    }

    func testCaptionFollowsTheVoiceByWords() {
        var call = Rehearsal()
        call.user("ciao")
        call.pc(.sentence(id: "s1", text: "Una due tre quattro"))
        call.happens(.saying("s1"))
        call.happens(.said(0.3))
        XCTAssertEqual(call.machine.scene.spoken, 0.25)
        call.happens(.said(0.2))
        XCTAssertEqual(call.machine.scene.spoken, 0.25, "never back")
        call.happens(.finished("s1"))
        XCTAssertEqual(call.machine.scene.spoken, 1)
    }

    func testEnglishErrorsAreNeverSaid() {
        var call = Rehearsal()
        call.user("ciao")
        call.pc(.sentence(id: "s1", text: "API Error: 529 Overloaded. Please try again"))
        call.pc(.turnEnd(.error, error: "unknown", text: "Error: request failed, please try again"))
        XCTAssertEqual(call.spoken.map(\.text), ["Qualcosa è andato storto: riprova a dirmelo."])
        XCTAssertFalse(call.machine.scene.lines.contains { $0.text.contains("Error") })
    }

    func testAnErrorInItalianIsSaid() {
        var call = Rehearsal()
        call.user("ciao")
        call.pc(.heard("id1"))
        call.pc(.turnEnd(.error, error: "limit", text: "Hai finito l'uso di Claude per ora: riprende alle 14."))
        XCTAssertEqual(call.spoken.map(\.text), ["Hai finito l'uso di Claude per ora: riprende alle 14."])
        XCTAssertEqual(call.machine.scene.state, .listening)
    }

    // MARK: Interruptions

    func testTalkingOverClaudeStopsIt() {
        var call = Rehearsal()
        call.user("raccontami tutto")
        call.pc(.heard("id1"))
        call.pc(.sentence(id: "s1", text: "Allora, ecco tutto."))
        call.happens(.saying("s1"))
        call.effects = []
        call.happens(.talksOver)
        XCTAssertEqual(call.effects, [.hold(true)], "at once, before any word")
        XCTAssertEqual(call.machine.scene.state, .listening)
        XCTAssertEqual(call.machine.ear, .open)
        call.happens(.words("aspetta"))
        XCTAssertTrue(call.effects.contains(.silence))
        XCTAssertEqual(call.sent, [.interrupt])
        // What was already travelling is not heard.
        call.effects = []
        call.pc(.sentence(id: "s2", text: "E poi c'è altro."))
        call.happens(.sentence("aspetta parlami solo di Chrome"))
        XCTAssertEqual(call.spoken, [])
        XCTAssertEqual(call.said, ["aspetta parlami solo di Chrome"])
        call.pc(.turnEnd(.interrupted, error: nil, text: nil))
        call.pc(.heard("id2"))
        call.pc(.sentence(id: "s3", text: "Chrome va bene."))
        XCTAssertEqual(call.spoken.map(\.id), ["s3"])
    }

    func testANoiseOnlyPausesClaude() {
        var call = Rehearsal()
        call.user("ciao")
        call.pc(.heard("id1"))
        call.pc(.sentence(id: "s1", text: "Eccomi qui."))
        call.happens(.saying("s1"))
        call.effects = []
        call.happens(.talksOver)
        call.pass(2)
        XCTAssertTrue(call.effects.contains(.hold(false)))
        XCTAssertTrue(call.effects.contains(.falseAlarm))
        XCTAssertFalse(call.effects.contains(.silence))
        XCTAssertEqual(call.sent, [])
        XCTAssertEqual(call.machine.scene.state, .speaking)
    }

    func testTouchInterruptsWithoutNewWords() {
        var call = Rehearsal()
        call.user("ciao")
        call.pc(.heard("id1"))
        call.pc(.sentence(id: "s1", text: "Una lunga storia."))
        call.happens(.saying("s1"))
        call.effects = []
        call.happens(.interrupt)
        XCTAssertEqual(call.sent, [.interrupt])
        XCTAssertEqual(call.machine.scene.state, .listening)
        call.pc(.sentence(id: "s2", text: "Che continua."))
        XCTAssertEqual(call.spoken, [])
        call.pc(.turnEnd(.interrupted, error: nil, text: nil))
        call.user("un'altra cosa")
        call.pc(.sentence(id: "s3", text: "Dimmi."))
        XCTAssertEqual(call.spoken.map(\.id), ["s3"])
    }

    // MARK: Muted

    func testMutedInEveryStateGoesOnAndHearsAgain() {
        let states: [(String, (inout Rehearsal) -> Void)] = [
            ("listening", { _ in }),
            ("thinking", { $0.user("ciao") }),
            ("speaking", {
                $0.user("ciao")
                $0.pc(.sentence(id: "s1", text: "Eccomi."))
                $0.happens(.saying("s1"))
            }),
            ("held", {
                $0.user("ciao")
                $0.pc(.sentence(id: "s1", text: "Eccomi."))
                $0.happens(.saying("s1"))
                $0.happens(.talksOver)
            }),
            ("asking", { $0.pc(Rehearsal.question()) }),
            ("offline", { $0.happens(.linkLost) }),
        ]
        for (name, reach) in states {
            var call = Rehearsal()
            reach(&call)
            let before = call.machine.ear
            call.happens(.mute(true))
            XCTAssertEqual(call.machine.ear, .closed, name)
            call.effects = []
            call.happens(.words("sì"))
            call.happens(.sentence("sì"))
            XCTAssertEqual(call.said, [], name)
            XCTAssertFalse(call.sent.contains(.permission(id: "q1", allow: true)), name)
            call.happens(.mute(false))
            XCTAssertEqual(call.machine.ear, name == "held" ? .overClaude : before, name)
            XCTAssertFalse(call.machine.isEnded, name)
        }
    }

    func testAMutedCallStillSpeaks() {
        var call = Rehearsal()
        call.user("ciao")
        call.happens(.mute(true))
        call.pc(.sentence(id: "s1", text: "Eccomi."))
        call.happens(.saying("s1"))
        XCTAssertEqual(call.machine.scene.state, .speaking)
        XCTAssertTrue(call.machine.scene.isMuted)
    }

    // MARK: Permission

    func testYesCountsOnlyAfterTheQuestion() {
        var call = Rehearsal()
        call.user("chiudi i programmi inutili")
        call.pc(.heard("id1"))
        call.pc(Rehearsal.question())
        call.effects = []
        call.user("sì")
        XCTAssertEqual(call.sent, [], "the question was not heard yet")
        call.hear("s-q1")
        call.user("sì vai pure")
        XCTAssertEqual(call.sent, [.permission(id: "q1", allow: true)])
        XCTAssertEqual(call.machine.scene.approval?.answer, true)
        XCTAssertNil(call.machine.scene.approval?.outcome)
        call.pc(.resolved(id: "q1", outcome: .allowed))
        XCTAssertEqual(call.machine.scene.approval?.outcome, .allowed)
        call.pass(3)
        XCTAssertNil(call.machine.scene.approval)
    }

    func testYesSaidOverTheQuestionDoesNotCount() {
        var call = Rehearsal()
        call.pc(Rehearsal.question())
        call.happens(.saying("s-q1"))
        call.happens(.talksOver)
        call.user("sì")
        XCTAssertEqual(call.sent, [])
        XCTAssertTrue(call.effects.contains(.hold(false)), "the question goes on")
    }

    func testAPlainNoIsTakenWhileTalking() {
        var call = Rehearsal()
        call.pc(Rehearsal.question())
        call.hear("s-q1")
        call.effects = []
        call.happens(.words("no"))
        call.pass(0.4)
        XCTAssertEqual(call.sent, [.permission(id: "q1", allow: false)])
        call.happens(.sentence("no"))
        XCTAssertEqual(call.said, [], "the same no is not something new for Claude")
    }

    func testNoWithSomethingMoreReachesClaude() {
        var call = Rehearsal()
        call.pc(Rehearsal.question())
        call.hear("s-q1")
        call.effects = []
        call.user("no prima salva il file di Blender")
        XCTAssertEqual(call.sent.first, .permission(id: "q1", allow: false))
        XCTAssertEqual(call.said, ["no prima salva il file di Blender"])
    }

    func testAnUnclearAnswerIsAskedAgainOnce() {
        var call = Rehearsal()
        call.pc(Rehearsal.question())
        call.hear("s-q1")
        call.effects = []
        call.user("ok ma cosa chiudi")
        XCTAssertEqual(call.sent, [])
        XCTAssertEqual(call.spoken.map(\.again), ["s-q1"])
        call.hear(call.spoken[0].id)
        call.user("dimmi prima cosa stanno facendo")
        XCTAssertEqual(call.sent, [], "nothing is allowed")
        XCTAssertEqual(call.said, ["dimmi prima cosa stanno facendo"])
    }

    func testHighRiskNeedsTheButton() {
        var call = Rehearsal()
        call.pc(Rehearsal.question(risk: true))
        call.hear("s-q1")
        call.user("sì")
        XCTAssertEqual(call.sent, [])
        XCTAssertEqual(call.machine.scene.approval?.needsButton, true)
        call.happens(.answer(true))
        XCTAssertEqual(call.sent, [.permission(id: "q1", allow: true)])
    }

    func testTwoQuestionsOneAfterTheOther() {
        var call = Rehearsal()
        call.pc(Rehearsal.question("q1"))
        call.pc(Rehearsal.question("q2"))
        XCTAssertEqual(call.machine.scene.approval?.id, "q1")
        call.happens(.answer(true))
        call.pc(.resolved(id: "q1", outcome: .allowed))
        XCTAssertEqual(call.machine.scene.approval?.id, "q2")
        XCTAssertNil(call.machine.scene.approval?.answer, "the first yes is not for the second")
        XCTAssertEqual(call.spoken.last?.again, "s-q2", "it was silenced with the first one: it must be heard")
        call.happens(.answer(false))
        XCTAssertEqual(call.sent, [.permission(id: "q1", allow: true), .permission(id: "q2", allow: false)])
    }

    func testTheTimeToAnswerDoesNotDependOnTheClockOfThePC() throws {
        for (seconds, expected) in [(-3600.0, 120.0), (3600, 120), (60, 60)] {
            var call = Rehearsal()
            call.pc(Rehearsal.question("q1", seconds: seconds))
            let approval = try XCTUnwrap(call.machine.scene.approval)
            XCTAssertEqual(approval.expiresAt.timeIntervalSince(approval.askedAt), expected, accuracy: 1)
        }
    }

    func testAnExpiredQuestionIsClosed() {
        var call = Rehearsal()
        call.pc(Rehearsal.question())
        call.happens(.saying("s-q1"))
        call.pc(.resolved(id: "q1", outcome: .expired))
        XCTAssertTrue(call.effects.contains(.silence))
        XCTAssertEqual(call.machine.scene.approval?.outcome, .expired)
        XCTAssertFalse(call.machine.isAsking)
        call.effects = []
        call.user("sì")
        XCTAssertEqual(call.sent, [], "too late")
        XCTAssertEqual(call.said, ["sì"])
    }

    // MARK: The connection

    func testASentenceSaidOfflineArrivesOnce() {
        var call = Rehearsal()
        call.happens(.linkLost)
        call.user("sei ancora lì")
        XCTAssertEqual(call.said, [])
        call.pc(.ready(resumed: true, running: false, approvals: []))
        XCTAssertEqual(call.said, ["sei ancora lì"])
        call.pc(.heard("id1"))
        call.happens(.linkLost)
        call.pc(.ready(resumed: true, running: true, approvals: []))
        XCTAssertEqual(call.said, ["sei ancora lì"], "the PC already has it")
    }

    func testAChatIsReadOnceFromTheStart() {
        let call = Rehearsal(chat: "c1")
        XCTAssertEqual(call.machine.scene.state, .working("Leggo la chat"))
        var again = Rehearsal(chat: "c1", ready: false)
        again.pc(.ready(resumed: false, running: false, approvals: []))
        XCTAssertEqual(again.said.count, 1)
    }

    func testAnUnconfirmedSentenceIsRepeatedThenTheLineIsRemade() {
        var call = Rehearsal()
        call.user("ciao")
        call.pass(13)
        XCTAssertEqual(call.said.count, 3)
        XCTAssertTrue(call.effects.contains(.reconnect))
        XCTAssertEqual(Set(call.effects.compactMap { if case .say(let id, _, _) = $0 { id } else { nil } }), ["id1"], "always with the same id")
    }

    func testAShortDropIsNotEvenSeen() {
        var call = Rehearsal()
        call.happens(.linkLost)
        call.pass(1)
        XCTAssertEqual(call.machine.scene.state, .listening)
        call.pass(0.5)
        XCTAssertEqual(call.machine.scene.state, .problem("Ho perso il PC, riprovo"))
        call.pass(4)
        XCTAssertEqual(call.spoken.map(\.text), ["Ho perso il PC, riprovo."])
        call.pass(30)
        XCTAssertEqual(call.machine.scene.state, .lost("Il PC non risponde"))
        call.effects = []
        call.happens(.retry)
        XCTAssertTrue(call.effects.contains(.connect))
        call.pc(.ready(resumed: true, running: false, approvals: []))
        XCTAssertEqual(call.spoken.map(\.text), ["Eccomi."])
    }

    func testAForgottenAnswerIsAskedAgain() {
        var call = Rehearsal()
        call.user("ciao")
        call.pc(.heard("id1"))
        call.happens(.linkLost)
        call.effects = []
        call.pc(.ready(resumed: false, running: false, approvals: []))
        XCTAssertEqual(call.spoken.map(\.text), ["Ho perso il filo: me lo ridici?"])
        call.hear(call.spoken[0].id)
        XCTAssertEqual(call.machine.scene.state, .listening)
    }

    func testAnswersAndResultsLostWithTheLineAreSentAgain() {
        var call = Rehearsal()
        call.pc(Rehearsal.question())
        call.pc(.request(id: "r1", op: "agenda_list", args: [:]))
        call.happens(.linkLost)
        call.happens(.answer(true))
        call.happens(.result(id: "r1", .done([:])))
        XCTAssertEqual(call.sent, [])
        guard case .question(let same) = Rehearsal.question() else { return XCTFail() }
        call.pc(.ready(resumed: true, running: true, approvals: [same]))
        XCTAssertEqual(call.sent, [.permission(id: "q1", allow: true), .result(id: "r1", .done([:]))])
    }

    func testTheSameRequestIsDoneOnce() {
        var call = Rehearsal()
        call.pc(.request(id: "r1", op: "agenda_add", args: ["title": "Dentista"]))
        call.happens(.result(id: "r1", .done(["id": "a1"])))
        call.pc(.request(id: "r1", op: "agenda_add", args: ["title": "Dentista"]))
        XCTAssertEqual(call.effects.filter { if case .perform = $0 { true } else { false } }.count, 1)
        XCTAssertEqual(call.sent.count, 2)
    }

    // MARK: Morning, waiting, sound and end

    func testMorningWithoutThePCIsReadByThePhone() {
        var call = Rehearsal(.briefing, ready: false)
        call.pass(5.5)
        XCTAssertFalse(call.effects.contains(.readTheDay))
        call.pass(1)
        XCTAssertEqual(call.effects.filter { $0 == .readTheDay }.count, 1)
        call.effects += call.machine.read(day: ["Buongiorno.", "Oggi hai un impegno."], at: call.now)
        XCTAssertEqual(call.spoken.map(\.text), ["Buongiorno.", "Oggi hai un impegno."])
        call.happens(.saying(call.spoken[0].id))
        XCTAssertEqual(call.machine.scene.state, .speaking)
    }

    func testClaudeSpeaksFirstInTheMorning() {
        var call = Rehearsal(.briefing)
        XCTAssertEqual(call.machine.scene.state, .thinking)
        call.pc(.sentence(id: "s1", text: "Buongiorno."))
        XCTAssertEqual(call.spoken.map(\.id), ["s1"])
    }

    func testWaitingPhrasesOnlyForRealWaits() {
        var call = Rehearsal()
        call.user("ciao")
        call.pc(.heard("id1"))
        call.pass(1.5)
        call.pc(.sentence(id: "s1", text: "Ciao."))
        XCTAssertEqual(call.spoken.map(\.kind), [.claude])
        call.hear("s1")
        call.pass(4)
        XCTAssertEqual(call.spoken.map(\.kind), [.claude, .filler])
    }

    func testThePhoneRingsInTheMiddle() {
        var call = Rehearsal()
        call.happens(.sound(false))
        XCTAssertEqual(call.machine.ear, .closed)
        call.pass(7)
        XCTAssertEqual(call.machine.scene.state, .lost("La chiamata è in pausa"))
        call.effects = []
        call.happens(.retry)
        XCTAssertTrue(call.effects.contains(.resumeSound))
        call.happens(.sound(true))
        XCTAssertEqual(call.machine.scene.state, .listening)
        XCTAssertEqual(call.machine.ear, .open)
    }

    func testClaudeSaysGoodbyeBeforeTheEnd() {
        var call = Rehearsal()
        call.user("ciao a dopo")
        call.pc(.sentence(id: "s1", text: "A dopo."))
        call.pc(.ended("Chiamata finita."))
        XCTAssertFalse(call.isOver)
        call.hear("s1")
        XCTAssertTrue(call.isOver)
    }

    func testAfterTheEndNothingHappens() {
        var call = Rehearsal()
        call.user("ciao")
        call.happens(.hangUp)
        XCTAssertTrue(call.isOver)
        call.effects = []
        call.pc(.sentence(id: "s1", text: "Eccomi."))
        call.user("ciao")
        call.pass(40)
        call.happens(.retry)
        XCTAssertEqual(call.effects, [])
    }
}
