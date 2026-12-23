import XCTest
@testable import YNALab

private let noon = Date(timeIntervalSince1970: 1_781_517_600) // Monday 15 June 2026, 12:00 in Italy

private var italy: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
    calendar.locale = Locale(identifier: "it_IT")
    return calendar
}

private func chat(_ id: String, _ state: ChatState = .done, ago minutes: Double = 1, unread: Bool = false, images: Int = 0,
                  reply: [ReplyWay] = [.note, .copy, .screen], question: ChatQuestion? = nil) -> PCChat {
    let at = noon.addingTimeInterval(-minutes * 60)
    return PCChat(id: id, title: id, project: "prova", state: state, activity: nil, since: at, updatedAt: at, lastUser: nil, lastClaude: nil,
                  images: images, thumbnails: (0..<min(4, images)).map(String.init), unread: unread, reply: reply, question: question)
}

private func message(_ id: String, _ role: ChatMessage.Role = .claude, _ text: String = "") -> ChatMessage {
    ChatMessage(id: id, role: role, text: text, at: noon, work: nil, images: [])
}

private func question(_ items: (String, Bool, [String])...) -> ChatQuestion {
    ChatQuestion(id: "q", items: items.map { text, multi, options in
        ChatQuestion.Item(header: text, text: text, multi: multi, options: options.map { ChatQuestion.Option(label: $0, detail: nil) })
    })
}

final class ChatShelfTests: XCTestCase {
    func testTheOnesThatNeedTheUserComeFirst() {
        let all = [chat("finita", .closed, ago: 1), chat("lavora", .working, ago: 2), chat("pausa", .done, ago: 3), chat("chiede", .asks, ago: 40),
                   chat("nuova", .done, ago: 9, unread: true)]
        XCTAssertEqual(ChatShelf.sorted(all).map(\.id), ["nuova", "chiede", "lavora", "finita", "pausa"])
    }

    func testTheFirstPageKeepsWhatIsOlder() {
        var shelf = ChatShelf()
        shelf.take(first: [chat("a", ago: 1), chat("b", .closed, ago: 10), chat("e", .closed, ago: 15)], limit: 3)
        XCTAssertFalse(shelf.isComplete)
        shelf.take(older: [chat("c", .closed, ago: 20)], limit: 3)
        XCTAssertTrue(shelf.isComplete)
        // "b" was deleted on the PC, "c" is older than the page.
        shelf.take(first: [chat("a", ago: 0), chat("d", .closed, ago: 5), chat("e", .closed, ago: 15)], limit: 3)
        XCTAssertEqual(Set(shelf.chats.map(\.id)), ["a", "d", "e", "c"])
        XCTAssertTrue(shelf.isComplete)
    }

    func testAWholePageIsEverything() {
        var shelf = ChatShelf()
        shelf.take(first: [chat("a"), chat("b", .closed)], limit: 2)
        shelf.take(first: [chat("a")], limit: 2)
        XCTAssertEqual(shelf.chats.map(\.id), ["a"])
        XCTAssertTrue(shelf.isComplete)
    }

    func testChatsClosedWhileThePhoneWasAwayLeaveTheOpenOnes() {
        var shelf = ChatShelf()
        shelf.take(first: [chat("a"), chat("b"), chat("c", .closed)])
        shelf.take(open: [chat("b", .working)])
        XCTAssertEqual(shelf.open.map(\.id), ["b"])
        XCTAssertEqual(shelf.closed.map(\.id), ["c"])
    }

    func testAChatIsPutInItsPlace() {
        var shelf = ChatShelf()
        shelf.put(chat("a", unread: true))
        shelf.put(chat("a", .working, unread: true))
        XCTAssertEqual(shelf.chats.count, 1)
        shelf.markRead("a")
        XCTAssertFalse(shelf.chats[0].unread)
    }
}

final class ChatLogTests: XCTestCase {
    func testTheEndIsRenewedAndTheRestStays() {
        var log = ChatLog()
        log.take(latest: [message("2"), message("3")], more: true)
        log.take(older: [message("1"), message("2")], more: false)
        log.take(latest: [message("3", .claude, "finito"), message("4")], more: true)
        XCTAssertEqual(log.messages.map(\.id), ["1", "2", "3", "4"])
        XCTAssertEqual(log.messages[2].text, "finito")
        XCTAssertFalse(log.more, "the beginning is already here")
    }

    func testAfterAHoleItBeginsAgain() {
        var log = ChatLog()
        log.take(latest: [message("1")], more: false)
        log.take(latest: [message("50"), message("51")], more: true)
        XCTAssertEqual(log.messages.map(\.id), ["50", "51"])
        XCTAssertTrue(log.more)
    }
}

final class OutgoingReplyTests: XCTestCase {
    private func news(_ state: ReplyDelivery.State, _ text: String? = nil) -> ReplyDelivery {
        ReplyDelivery(id: "d1", clientId: "c1", chatId: "a", state: state, text: text)
    }

    func testARefusedOneGoesAgainWithTheSameName() {
        var reply = OutgoingReply(text: "sì", way: .note, id: "c1")
        reply.state = .unsent("Il PC non risponde.")
        reply.beginAgain(newID: "c2")
        XCTAssertEqual(reply.id, "c1")
        XCTAssertEqual(reply.state, .sending)
    }

    func testAFailedOrDoubtfulOneGetsANewName() {
        for state in [ReplyDelivery.State.failed, .uncertain] {
            var reply = OutgoingReply(text: "sì", way: .note, id: "c1")
            reply.receive(news(state, "perché"))
            XCTAssertEqual(reply.problem, "perché")
            reply.beginAgain(newID: "c2")
            XCTAssertEqual(reply.id, "c2")
            XCTAssertNil(reply.delivery)
        }
    }

    func testItIsRecognisedInTheChat() {
        var reply = OutgoingReply(text: "Vai", way: .note, known: ["1"], id: "c1")
        XCTAssertFalse(reply.isIn([message("1", .user, "Vai")]), "the same words said before")
        XCTAssertFalse(reply.isIn([message("2", .claude, "Vai")]))
        XCTAssertTrue(reply.isIn([message("2", .user, "Vai\n")]))
        reply.receive(news(.sent))
        XCTAssertTrue(reply.isIn([message("d1", .user, "altro")]))
    }

    func testTheFateIsFollowed() {
        var reply = OutgoingReply(text: "sì", way: .note, id: "c1")
        for (news, state) in [(news(.sent), OutgoingReply.State.sent), (news(.delivered), .delivered), (news(.working), .working), (news(.answered), .answered)] {
            reply.receive(news)
            XCTAssertEqual(reply.state, state)
        }
    }
}

final class ChatAnswerTests: XCTestCase {
    func testOneChoice() {
        var answer = ChatAnswer(question(("Quale?", false, ["Alba", "Notte"])))
        XCTAssertFalse(answer.isComplete)
        answer.choose("Alba", in: 0)
        answer.choose("Notte", in: 0)
        XCTAssertEqual(answer.text, "Notte")
        XCTAssertTrue(answer.isComplete)
    }

    func testMoreQuestions() {
        var answer = ChatAnswer(question(("Luci", true, ["Sala", "Cucina", "Scale"]), ("Tono", false, ["Caldo", "Freddo"])))
        answer.choose("Scale", in: 0)
        answer.choose("Sala", in: 0)
        XCTAssertFalse(answer.isComplete)
        answer.choose("Caldo", in: 1)
        XCTAssertEqual(answer.text, "Luci: Sala, Scale\nTono: Caldo")
        answer.choose("Sala", in: 0)
        answer.choose("Scale", in: 0)
        XCTAssertFalse(answer.isComplete)
    }

    func testPicturesFollowTheirNames() {
        func image(_ id: String, _ caption: String?) -> ChatImage { ChatImage(id: id, width: 16, height: 10, caption: caption) }
        let which = question(("Quale?", false, ["Alba", "Notte"]))
        XCTAssertEqual(which.pictures(from: [image("1", "La notte"), image("2", "L'alba")])?.map(\.id), ["2", "1"])
        XCTAssertEqual(which.pictures(from: [image("1", nil), image("2", nil)])?.map(\.id), ["1", "2"])
        XCTAssertNil(which.pictures(from: [image("1", nil)]))
        XCTAssertNil(question(("A", false, ["1", "2"]), ("B", false, ["1", "2"])).pictures(from: [image("1", nil), image("2", nil)]))
    }
}

final class ChatWordsTests: XCTestCase {
    func testStates() {
        XCTAssertEqual(ChatWords.state(chat("a", .working, ago: 4), now: noon), "Sta lavorando da 4 minuti")
        XCTAssertEqual(ChatWords.state(chat("a", .working, ago: 0.2), now: noon), "Sta lavorando da poco")
        XCTAssertEqual(ChatWords.state(chat("a", .done, unread: true, images: 3), now: noon), "3 immagini da vedere")
        XCTAssertEqual(ChatWords.state(chat("a", .asks, unread: true, images: 1), now: noon), "Un'immagine da vedere")
        XCTAssertEqual(ChatWords.state(chat("a", .asks), now: noon), "Ti ha fatto una domanda")
        XCTAssertEqual(ChatWords.state(chat("a", .done, unread: true), now: noon), "Ha finito, da leggere")
        XCTAssertEqual(ChatWords.state(chat("a", .done, images: 3), now: noon), "In pausa")
        XCTAssertEqual(ChatWords.state(chat("a", .closed), now: noon), "Finita")
    }

    func testARowIsOneSentence() {
        XCTAssertEqual(ChatWords.spoken(chat("Rendering", .done, ago: 2, unread: true, images: 3), now: noon), "Rendering, 3 immagini da vedere, da leggere, 2 minuti fa")
    }

    func testTimes() {
        func short(_ minutes: Double) -> String { ChatWords.short(noon.addingTimeInterval(-minutes * 60), now: noon, calendar: italy) }
        XCTAssertEqual(short(0.5), "ora")
        XCTAssertEqual(short(18), "18 min")
        XCTAssertEqual(short(200), "08:40")
        XCTAssertEqual(short(15 * 60), "ieri")
        XCTAssertEqual(short(3 * 1440), "venerdì")
        XCTAssertEqual(short(20 * 1440), "26 mag")
        func ago(_ minutes: Double) -> String { ChatWords.ago(noon.addingTimeInterval(-minutes * 60), now: noon, calendar: italy) }
        XCTAssertEqual(ago(0.1), "adesso")
        XCTAssertEqual(ago(1), "un minuto fa")
        XCTAssertEqual(ago(75), "un'ora fa")
        XCTAssertEqual(ago(15 * 60), "ieri alle 21:00")
        XCTAssertEqual(ago(20 * 1440), "il 26 maggio")
        XCTAssertEqual(ChatWords.heading(noon.addingTimeInterval(-3 * 86400), now: noon, calendar: italy), "venerdì 12 giugno")
    }

    func testWork() {
        XCTAssertEqual(ChatWords.work(.init(seconds: 840, tools: 37), images: 3), "Ha lavorato 14 minuti, 3 immagini")
        XCTAssertEqual(ChatWords.work(.init(seconds: 40, tools: 1), images: 0), "Ha lavorato 40 secondi, un passaggio")
        XCTAssertEqual(ChatWords.work(.init(seconds: 3700, tools: 0), images: 0), "Ha lavorato un'ora")
    }
}

final class ChatTextTests: XCTestCase {
    private func plain(_ text: String) -> [String] {
        ChatText(text).blocks.map { block in
            switch block {
            case .paragraph(let t): "p:\(String(t.characters))"
            case .heading(let t): "h:\(String(t.characters))"
            case .item(let level, let mark, let t): "\(level)\(mark)\(String(t.characters))"
            case .code(let t): "c:\(t)"
            case .table(let rows): "t:" + rows.map { $0.map { String($0.characters) }.joined(separator: "|") }.joined(separator: "/")
            case .quote(let t): "q:\(String(t.characters))"
            case .rule: "-"
            }
        }
    }

    func testParagraphsAndLists() {
        XCTAssertEqual(plain("## Fatto\nPrima riga\nseconda\n\n- uno\n  che continua\n  - dentro\n2. due\n- [x] già"),
                       ["h:Fatto", "p:Prima riga\nseconda", "0•uno che continua", "1•dentro", "02.due", "0✓già"])
    }

    func testCodeIsLeftAsItIs() {
        XCTAssertEqual(plain("Così:\n```swift\n# non un titolo\n- né un elenco\n```\nfine"), ["p:Così:", "c:# non un titolo\n- né un elenco", "p:fine"])
        XCTAssertEqual(plain("```\nmai chiuso"), ["c:mai chiuso"])
    }

    func testTables() {
        XCTAssertEqual(plain("| Nome | Peso |\n|---|---:|\n| a \\| b | 3 |\n| solo |"), ["t:Nome|Peso/a | b|3/solo|"])
        XCTAssertEqual(plain("uno | due"), ["p:uno | due"])
    }

    func testQuotesAndRules() {
        XCTAssertEqual(plain("> citato\n> ancora\n---\n**testo**"), ["q:citato\nancora", "-", "p:testo"])
        XCTAssertEqual(plain("*corsivo* e 3 * 4"), ["p:corsivo e 3 * 4"])
        XCTAssertEqual(plain("2026. anno"), ["p:2026. anno"])
    }

    func testOnlyWebLinksCanBeTouched() {
        let links = ChatText.inline("[a](https://esempio.it) [b](file:///C:/x) [c](ynalab://pc)").runs.compactMap(\.link)
        XCTAssertEqual(links.map(\.absoluteString), ["https://esempio.it"])
    }

    func testLongTextsAreFolded() {
        let line = String(repeating: "a", count: 100)
        let long = ChatText(Array(repeating: line, count: 10).joined(separator: "\n\n"))
        XCTAssertEqual(long.head(300)?.count, 3)
        XCTAssertNil(long.head(800), "too little to hide")
        XCTAssertNil(ChatText("corto").head(300))
    }
}

final class ChatPicturesTests: XCTestCase {
    func testTheOldestPicturesLeaveFirst() throws {
        let folder = URL.temporaryDirectory.appending(path: "pictures-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for i in 1...4 {
            let file = folder.appending(path: "\(i).jpg")
            try Data(count: 1000).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(i) * 1000)], ofItemAtPath: file.path)
        }
        ChatPictures.makeRoom(in: folder, limit: 2500)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["3.jpg", "4.jpg"])
    }
}
