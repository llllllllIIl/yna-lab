import AVFAudio
import Network
import XCTest
@testable import YNALab

final class VoiceConsentTests: XCTestCase {
    func testYes() {
        for text in ["Sì", "si vai pure", "ok procedi", "va bene", "certo", "d'accordo", "sì dai", "sì sì", "ok grazie", "fallo pure", "sì per favore", "perfetto vai", "ma sì"] {
            XCTAssertEqual(VoiceConsent.parse(text), true, text)
        }
    }

    func testNo() {
        for text in ["No", "no no", "no grazie", "aspetta un attimo", "meglio di no", "annulla", "fermo", "lascia stare", "ok aspetta", "certo che no", "non farlo", "no prima salva"] {
            XCTAssertEqual(VoiceConsent.parse(text), false, text)
        }
    }

    func testAnythingElseIsUnclear() {
        for text in ["", "sì però no", "forse sì", "non lo so", "ok ma cosa cancelli", "sì?", "e certo", "ok e", "va bene Discord ma non Steam", "che cosa chiudi", "perché non lo chiudi tu?", "dai", "sicuro"] {
            XCTAssertNil(VoiceConsent.parse(text), text)
        }
    }

    /// Speech recognition may miss the question mark, and a yes inside a sentence is not a yes.
    func testQuestionsAndSentencesAllowNothing() {
        for text in ["Sei sicuro?", "sei sicuro", "Sicuro?", "sicuro", "Ok?", "Perché no?", "Cosa si apre?", "cosa si apre", "si apre anche la posta",
                     "ok ma prima dimmi cosa fai", "vai a vedere il meteo", "sì però no"] {
            XCTAssertNil(VoiceConsent.parse(text), text)
        }
    }

    func testOnlyAPlainNoCountsEarly() {
        XCTAssertTrue(VoiceConsent.isPlainNo("no"))
        XCTAssertTrue(VoiceConsent.isPlainNo("eh aspetta"))
        XCTAssertFalse(VoiceConsent.isPlainNo("non"))
        XCTAssertFalse(VoiceConsent.isPlainNo("sì"))
    }

    func testMoreThanANo() {
        XCTAssertTrue(VoiceConsent.saysMore("no prima salva il file di Blender"))
        XCTAssertFalse(VoiceConsent.saysMore("no aspetta un attimo"))
    }
}

final class SpeechTextTests: XCTestCase {
    func testDropsCodePathsAndLinks() {
        let raw = "Fatto! Ho eseguito `Get-Process | Stop-Process -Name chrome` e salvato in C:\\Users\\mario\\note.txt. Dettagli su https://example.com/x\n```powershell\nGet-Process\n```\n**Tutto ok.**"
        XCTAssertEqual(SpeechText.clean(raw), "Fatto! Ho eseguito e salvato. Dettagli Tutto ok.")
    }

    func testPlainSentencesAreUntouched() {
        for text in ["Chiudo Chrome e Discord, lascio aperto Claude.", "Uso l'iPhone e macOS, versione 3.5.", "Il processore è al 62%.", "Vuoi continuare o no?"] {
            XCTAssertEqual(SpeechText.clean(text), text)
        }
    }

    func testNamesAreKeptAndCommandsAreNot() {
        XCTAssertEqual(SpeechText.clean("Apri `Blender` e poi `villa_finale.blend`."), "Apri Blender e poi villa finale.")
        XCTAssertEqual(SpeechText.clean("`Remove-Item -Recurse`"), "")
        XCTAssertFalse(SpeechText.clean("Uso mcp__ynalab__click per premere.").contains("mcp"))
    }

    func testMachineTalk() {
        for text in ["API Error: 500 internal", "Error: connection refused", "The request failed, please try again", "{\"error\": 1}"] {
            XCTAssertTrue(SpeechText.isMachineTalk(text), text)
        }
        for text in ["Ho trovato un errore nel file.", "Il login è scaduto, rientra.", "Apri The Last of Us?"] {
            XCTAssertFalse(SpeechText.isMachineTalk(text), text)
        }
    }

    func testUnitsAloud() {
        XCTAssertEqual(SpeechText.aloud("Usa 4,8 GB, il 62%, alle 14:05."), "Usa 4,8 giga, il 62 per cento, alle 14 e 5.")
        XCTAssertEqual(SpeechText.aloud("Alle 15:00 sul PC."), "Alle 15 sul pi ci.")
    }
}

final class VoiceHearingTests: XCTestCase {
    func testASentenceEndsWithSilence() {
        var turn = EndOfTurn()
        XCTAssertFalse(turn.isOver(at: 5))
        turn.voice(at: 10)
        turn.heard("il PC è lento", at: 10)
        XCTAssertFalse(turn.isOver(at: 10.6))
        XCTAssertTrue(turn.isOver(at: 10.9))
        turn.voice(at: 10.8)
        XCTAssertFalse(turn.isOver(at: 10.9), "talking again")
        turn.reset()
        XCTAssertFalse(turn.isOver(at: 20))
    }

    func testWhoLooksForAWordIsLeftAlone() {
        var turn = EndOfTurn()
        turn.voice(at: 1)
        turn.heard("chiudi Chrome e", at: 1)
        XCTAssertFalse(turn.isOver(at: 2.2))
        XCTAssertTrue(turn.isOver(at: 2.6))
    }

    func testATelevisionDoesNotTalkForEver() {
        var turn = EndOfTurn()
        for i in 0..<130 {
            turn.voice(at: Double(i) / 2)
            turn.heard("parola \(i)", at: Double(i) / 2)
        }
        XCTAssertTrue(turn.isOver(at: 64.6))
    }

    func testTheGateHearsAVoiceAndNotItsEcho() {
        var gate = VoiceGate()
        for _ in 0..<200 { gate.hear(-60, overClaude: false) }
        XCTAssertFalse(gate.isTalking)
        // Claude comes back at -48, for two seconds.
        for i in 0..<200 { gate.hear(i % 3 == 0 ? -48 : -52, overClaude: true) }
        XCTAssertFalse(gate.isTalking)
        var slices = 0
        while !gate.isTalking, slices < 100 {
            gate.hear(-25, overClaude: true)
            slices += 1
        }
        XCTAssertLessThanOrEqual(slices, 20, "within 200 ms")
    }

    func testAfterAFalseAlarmTheGateWaitsLonger() {
        var gate = VoiceGate()
        let before = gate.needed
        gate.wasWrong()
        XCTAssertGreaterThan(gate.needed, before)
    }

    func testNamesHeardWrong() {
        XCTAssertEqual(HeardText.corrected("Ehi cloud apri spotifai"), "Ehi Claude apri Spotify")
        XCTAssertEqual(HeardText.corrected("salvalo sul cloud"), "salvalo sul cloud")
    }

    func testWaitingPhrasesAreNeverTheSameTwice() {
        var phrases = WaitingPhrases()
        XCTAssertNil(phrases.next(waiting: 1, kind: nil, at: 0))
        var said: [String] = []
        var now = 0.0
        for _ in 0..<12 {
            now += 30
            said.append(phrases.next(waiting: 25, kind: nil, at: now) ?? "nothing")
        }
        XCTAssertFalse(said.contains("nothing"))
        for (a, b) in zip(said, said.dropFirst()) { XCTAssertNotEqual(a, b) }
        XCTAssertNil(phrases.next(waiting: 25, kind: nil, at: now + 5), "not too often")
    }
}

final class VoiceMessagesTests: XCTestCase {
    private func parse(_ json: String) throws -> FromPC.Numbered? { try FromPC.parse(Data(json.utf8)) }

    func testMessagesOfTheContract() throws {
        XCTAssertEqual(try parse(#"{"type":"heard","seq":3,"id":"u1"}"#)?.message, .heard("u1"))
        XCTAssertEqual(try parse(#"{"type":"heard","seq":3,"id":"u1"}"#)?.seq, 3)
        XCTAssertEqual(try parse(#"{"type":"audio","seq":4,"id":"s1","rate":44100}"#)?.message, .audio(id: "s1", rate: 44_100))
        XCTAssertEqual(try parse(#"{"type":"turn_end","seq":5,"outcome":"error","error":"limit","text":"Basta."}"#)?.message, .turnEnd(.error, error: "limit", text: "Basta."))
        XCTAssertEqual(try parse(#"{"type":"show_chat","seq":6,"chatId":"c1","image":null}"#)?.message, .showChat("c1", image: nil))
        XCTAssertNil(try parse(#"{"type":"something new","seq":7}"#))
    }

    func testAQuestion() throws {
        let message = try parse(#"{"type":"permission_request","seq":8,"id":"q1","sentence":"s4","question":"Chiudo Steam?","details":"x","risk":"high","expiresAt":"2026-12-22T09:43:00Z"}"#)?.message
        guard case .question(let question)? = message else { return XCTFail() }
        XCTAssertTrue(question.isHighRisk)
        XCTAssertEqual(question.sentence, "s4")
        XCTAssertEqual(question.expiresAt, try Date("2026-12-22T09:43:00Z", strategy: .iso8601))
        XCTAssertNotNil(FromPC.date("2026-12-22T09:43:00.123+01:00"))
    }

    func testARequestIsReadWhateverTheClockOfThePC() throws {
        let message = try parse(#"{"type":"phone_request","seq":9,"id":"r1","op":"app_open","args":{"section":"alarms"},"expiresAt":"2020-01-01T00:00:00Z"}"#)
        guard case .request(let id, let op, let args)? = message?.message else { return XCTFail("not a request") }
        XCTAssertEqual([id, op, args["section"]?.string], ["r1", "app_open", "alarms"])
    }

    func testOnlyChangesOfTheContextTravel() {
        var context = CallContext(sight: .pc(1), chat: "c1", agenda: [["id": "a1"]])
        let now = Date()
        let all = context.changes(since: nil, now: now)
        XCTAssertEqual(all["view"], "pc")
        XCTAssertEqual(all["screen"], 1)
        XCTAssertEqual(all["chat"], "c1")
        XCTAssertNotNil(all["now"])
        let told = context
        context.chat = nil
        guard case .object(let fields) = context.changes(since: told, now: now) else { return XCTFail() }
        XCTAssertEqual(fields.keys.sorted(), ["chat", "now"])
        XCTAssertEqual(fields["chat"], .null, "no chat is open any more")
    }
}

final class VoiceMorningTests: XCTestCase {
    private let now = DateComponents(calendar: .current, year: 2026, month: 12, day: 22, hour: 7, minute: 30).date!

    func testTheDayInAFewSentences() {
        let agenda: [JSONValue] = [
            ["title": "Consegna rendering", "start": "2026-12-22T17:30", "end": "2026-12-22T18:30", "priority": true],
            ["title": "Dentista", "start": "2026-12-22T10:00", "end": "2026-12-22T11:00"],
            ["title": "Palestra", "start": "2026-12-23T10:00", "end": "2026-12-23T11:00"],
            ["title": "Colazione", "start": "2026-12-22T06:00", "end": "2026-12-22T06:30"],
        ]
        XCTAssertEqual(MorningReading.sentences(agenda, now: now), [
            "Buongiorno.", "Il PC non risponde, quindi ti leggo io la giornata.", "Oggi hai due impegni.",
            "Alle 10: Dentista.", "Poi alle 17 e mezza: Consegna rendering, è importante.", "Buona giornata.",
        ])
    }

    func testWhatLastsAllDayComesLast() {
        let agenda: [JSONValue] = [
            ["title": "Compleanno di Sara", "start": "2026-12-22"],
            ["title": "Fiera", "start": "2026-12-21", "end": "2026-12-22"],
            ["title": "Vacanza", "start": "2026-12-23", "end": "2026-12-26"],
            ["title": "Dentista", "start": "2026-12-22T10:00", "end": "2026-12-22T11:00"],
        ]
        XCTAssertEqual(MorningReading.sentences(agenda, now: now).dropFirst(2), [
            "Oggi hai tre impegni.", "Alle 10: Dentista.", "Per tutto il giorno: Fiera.", "Per tutto il giorno: Compleanno di Sara.", "Buona giornata.",
        ])
    }

    func testAnEmptyDay() {
        XCTAssertEqual(MorningReading.sentences([], now: now).last, "Oggi non hai impegni in agenda. Buona giornata.")
    }
}

/// The sound of a call, where nothing is heard but everything takes its time.
@MainActor
final class VoiceSoundTests: XCTestCase {
    private func make(pc: Bool) -> (CallVoice, () -> [String]) {
        let voice = CallVoice(output: ClockOutput(), maker: QuietVoice(), usesPC: pc, speed: 1.3)
        var ended: [String] = []
        voice.onEnd = { ended.append($0) }
        return (voice, { ended })
    }

    private func wait(_ limit: Double, _ voice: CallVoice, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(limit)
        while !done(), Date() < end {
            voice.update()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func pcm(_ seconds: Double) -> Data { Data(count: Int(seconds * 24_000) * 2) }

    func testSentencesInOrder() async {
        let (voice, ended) = make(pc: false)
        voice.speak(.init(id: "a", text: "Uno.", kind: .claude))
        voice.speak(.init(id: "b", text: "Due.", kind: .claude))
        voice.soundIsBack(speed: 1.3)
        await wait(5, voice) { ended().count == 2 }
        XCTAssertEqual(ended(), ["a", "b"])
        XCTAssertTrue(voice.isSilent)
    }

    func testThePCVoiceIsUsedAlsoOutOfOrder() async {
        let (voice, ended) = make(pc: true)
        voice.soundIsBack(speed: 1)
        voice.speak(.init(id: "a", text: "Una frase abbastanza lunga da riconoscere.", kind: .claude))
        voice.speak(.init(id: "b", text: "Un'altra frase abbastanza lunga.", kind: .claude))
        voice.receive(sound: pcm(0.3), rate: 24_000, for: "b")
        voice.receive(sound: pcm(0.3), rate: 24_000, for: "a")
        let started = Date()
        await wait(5, voice) { ended().count == 2 }
        XCTAssertEqual(ended(), ["a", "b"])
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.6, "the sounds of the PC, not the longer ones of the phone")
    }

    func testALatePCDoesNotStopTheCall() async {
        let (voice, ended) = make(pc: true)
        voice.soundIsBack(speed: 1.3)
        voice.speak(.init(id: "a", text: "Ciao.", kind: .claude))
        voice.noSound(for: "a")
        voice.speak(.init(id: "b", text: "Ciao.", kind: .claude))
        await wait(8, voice) { ended().count == 2 }
        XCTAssertEqual(ended(), ["a", "b"])
    }

    func testAfterSilenceNothingEnds() async {
        let (voice, ended) = make(pc: false)
        voice.soundIsBack(speed: 1)
        voice.speak(.init(id: "a", text: "Una frase lunga che nessuno vuole sentire.", kind: .claude))
        try? await Task.sleep(for: .milliseconds(200))
        voice.silence()
        voice.speak(.init(id: "b", text: "Breve.", kind: .claude))
        await wait(5, voice) { !ended().isEmpty }
        XCTAssertEqual(ended(), ["b"])
    }

    func testTheMouthMovesOnlyWithTheVoice() {
        let track = MouthTrack()
        track.append([0.5, 0.8], count: 960, now: 0)
        XCTAssertEqual(track.level(at: 500), 0.8, accuracy: 0.001)
        XCTAssertEqual(track.level(at: 2_000), 0)
        track.append([0.3], count: 480, now: 5_000)
        XCTAssertEqual(track.level(at: 4_000), 0)
        XCTAssertEqual(track.level(at: 5_100), 0.3, accuracy: 0.001)
    }

    func testVoicesAreKeptAndSpeedHasLimits() {
        let defaults = UserDefaults(suiteName: "voice-tests")!
        defaults.removePersistentDomain(forName: "voice-tests")
        let connection = Connection(), banners = Banners()
        func catalog() -> VoiceCatalog { VoiceCatalog(connection: connection, events: EventStream(connection: connection), sound: AudioSessionOwner(), banners: banners, defaults: defaults) }
        let first = catalog()
        first.show(VoicePack(install: .init(state: .installed, done: 1, total: 1, error: nil), voices: [.init(id: "F1", name: "Giulia", description: "Calda", installed: true, sizeMb: 4)]))
        first.choose(first.pcVoices[0])
        first.speed = 3
        XCTAssertEqual(first.speed, 1.3)
        XCTAssertEqual(first.pcVoice, "F1")
        XCTAssertEqual(catalog().pcVoice, "F1", "also before the PC answers")
    }
}

@MainActor
final class VoiceEyeTests: XCTestCase {
    private final class Seen {
        var pictures: [Data?] = []
    }

    func testPicturesOfTheExtensionArrive() async throws {
        let seen = Seen()
        let receiver = FrameReceiver { seen.pictures.append($0) }
        receiver.start()
        defer { receiver.stop() }
        try await Task.sleep(for: .milliseconds(300))
        let connection = NWConnection(host: "127.0.0.1", port: .init(rawValue: FrameReceiver.port)!, using: .tcp)
        connection.start(queue: .main)
        let picture = Data(repeating: 7, count: 100_000)
        // The length in four bytes, the picture, and the sign that nothing changed.
        connection.send(content: Data([0x00, 0x01, 0x86, 0xA0]) + picture + Data([0, 0, 0, 0]), completion: .idempotent)
        let end = Date().addingTimeInterval(5)
        while seen.pictures.count < 2, Date() < end { try await Task.sleep(for: .milliseconds(20)) }
        connection.cancel()
        XCTAssertEqual(seen.pictures, [picture, nil])
    }
}
