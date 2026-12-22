import XCTest
@testable import YNALab

final class HostAddressTests: XCTestCase {
    func testWhatPeopleType() {
        XCTAssertEqual(HostAddress.parse(" 192.168.1.20 "), HostAddress(host: "192.168.1.20"))
        XCTAssertEqual(HostAddress.parse("http://192.168.1.20:8765/pairing"), HostAddress(host: "192.168.1.20"))
        XCTAssertEqual(HostAddress.parse("PC-Casa.local"), HostAddress(host: "pc-casa.local"))
        XCTAssertEqual(HostAddress.parse("pc-casa:9000"), HostAddress(host: "pc-casa", port: 9000))
        XCTAssertEqual(HostAddress.parse("[fd7a::1]:8765"), HostAddress(host: "fd7a::1"))
        XCTAssertEqual(HostAddress.parse("fd7a::1"), HostAddress(host: "fd7a::1"))
    }

    func testNothingUsable() {
        for text in ["", "   ", "http://", "pc casa", "192.168.1.20:porta", "pc:0", "pc:70000", "[fd7a::1", "città"] {
            XCTAssertNil(HostAddress.parse(text), text)
        }
    }

    func testAddressesAlwaysMakeALink() {
        XCTAssertEqual(HostAddress(host: "fd7a::1").url("/health")?.absoluteString, "http://[fd7a::1]:8765/health")
        XCTAssertEqual(HostAddress(host: "pc", port: 80).url(scheme: "ws", "/ws/call", [URLQueryItem(name: "token", value: "a+b")])?.absoluteString,
                       "ws://pc:80/ws/call?token=a%2Bb")
    }
}

final class PCAddressTests: XCTestCase {
    private let home = PCAddress(address: HostAddress(host: "192.168.1.20"), kind: .lan)
    private let away = PCAddress(address: HostAddress(host: "100.64.0.7"), kind: .tailscale)

    func testTheOneThatAnsweredLastComesFirst() {
        var recent = away
        recent.lastOK = Date()
        XCTAssertEqual(PCAddress.ranked([home, recent]).map(\.kind), [.tailscale, .lan])
        XCTAssertEqual(PCAddress.ranked([away, home]).map(\.kind), [.lan, .tailscale])
    }

    func testMergeKeepsWhatTheUserTypedAndForgetsWhatIsOld() {
        let now = Date()
        var old = home
        old.lastOK = now.addingTimeInterval(-90 * 86_400)
        var typed = PCAddress(address: HostAddress(host: "pc.example"), kind: .manual)
        typed.lastOK = now.addingTimeInterval(-90 * 86_400)
        XCTAssertEqual(PCAddress.merge([old, typed], with: [away], now: now).map(\.address.host), ["pc.example", "100.64.0.7"])
    }

    func testARaceIsWonByAValidAnswer() async {
        let health = HealthInfo(name: "YNA Lab", version: "2.0.0", hostname: "PC-Casa", id: "a", api: 2)
        let winner = await AddressRace.run([home, away], stagger: .milliseconds(5)) { $0.kind == .tailscale ? health : nil }
        XCTAssertEqual(winner?.address, away)
        let nobody = await AddressRace.run([home, away], stagger: .milliseconds(5)) { _ in nil }
        XCTAssertNil(nobody)
    }
}

final class PairingLinkTests: XCTestCase {
    func testTheCodeOnThePC() {
        let link = PairingLink(text: "ynalab://pair?v=1&id=abc&name=PC%20Casa&code=123456&p=8765&h=192.168.1.20&h=fd7a::1&h=pc.local")
        XCTAssertEqual(link?.name, "PC Casa")
        XCTAssertEqual(link?.code, "123456")
        XCTAssertEqual(link?.hosts.map(\.host), ["192.168.1.20", "fd7a::1", "pc.local"])
    }

    func testOtherCodes() {
        for text in ["https://example.com", "ynalab://pair?v=2&id=a&code=123456&h=pc", "ynalab://pair?v=1&id=a&code=12345&h=pc",
                     "ynalab://pair?v=1&code=123456&h=pc", "ynalab://pair?v=1&id=a&code=123456"] {
            XCTAssertNil(PairingLink(text: text), text)
        }
    }
}

@MainActor
final class ConnectionTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "test-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    func testTheAddressOfVersion1IsStillGood() {
        let d = defaults()
        d.set("192.168.1.20", forKey: "bridgeHost")
        XCTAssertEqual(Connection.savedAddresses(d).map(\.address), [HostAddress(host: "192.168.1.20")])
        d.set("http://192.168.1.21:8765/", forKey: "bridgeHost") // version 1 crashed at every start with this one
        XCTAssertEqual(Connection.savedAddresses(d).map(\.address), [HostAddress(host: "192.168.1.21")])
        d.set("???", forKey: "bridgeHost")
        XCTAssertTrue(Connection.savedAddresses(d).isEmpty)
    }

    func testMeaningOfErrors() {
        XCTAssertTrue(BridgeClient.meaning(of: URLError(.cancelled)) is CancellationError)
        XCTAssertEqual(BridgeClient.meaning(of: URLError(.timedOut)) as? BridgeError, .offline)
        let denied = URLError(.notConnectedToInternet, userInfo: ["_NSURLErrorNWPathKey": "unsatisfied (Local network prohibited)"])
        XCTAssertEqual(BridgeClient.meaning(of: denied) as? BridgeError, .localNetworkDenied)
    }
}

final class RouteTests: XCTestCase {
    func testPaths() {
        XCTAssertEqual(Route(path: "music"), .tab(.music))
        XCTAssertEqual(Route(path: "claude/chat/8f0c"), .chat("8f0c"))
        XCTAssertEqual(Route(path: "claude/notices"), .notices)
        XCTAssertEqual(Route(path: "call/briefing"), .call(.briefing))
        XCTAssertEqual(Route(path: "pc/screen/1"), .screen(1))
        XCTAssertEqual(Route(path: "pc/screen"), .screen(0))
        XCTAssertEqual(Route(path: "settings"), .settings(.home))
        XCTAssertEqual(Route(path: "settings/voice"), .settings(.voice))
        for path in ["", "nowhere", "claude/chat", "call/moon", "settings/nothing", "music/equalizer/1"] { XCTAssertNil(Route(path: path), path) }
    }

    @MainActor
    func testOpeningAPlaceLeavesTheOthers() {
        let router = Router()
        router.open(.screen(1))
        XCTAssertEqual(router.tab, .pc)
        XCTAssertEqual(router.cover, .screen(1))
        router.open(.chat("a"))
        XCTAssertNil(router.cover)
        XCTAssertEqual(router.claude, [.chat("a")])
        XCTAssertFalse(router.showsTabBar)
        router.open(.newAlarm)
        XCTAssertTrue(router.showsTabBar)
        XCTAssertTrue(router.take(.newAlarm))
        XCTAssertFalse(router.take(.newAlarm))
    }
}

final class ContractTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try BridgeJSON.decoder.decode(type, from: Data(json.utf8))
    }

    func testChat() throws {
        let chat = try decode(PCChat.self, """
        {"id":"8f","title":"Rendering","project":"Cucina","state":"asks","activity":null,"since":"2026-12-22T09:38:00Z","updatedAt":"2026-12-22T09:39:00Z",
         "lastUser":"Rifalle","lastClaude":"Ecco","images":3,"thumbnails":["12","13"],"unread":true,"reply":["resume","copy","other"],
         "question":{"id":"q1","items":[{"header":"Cucina","text":"Quale porto in 4K?","multi":false,"options":[{"label":"La prima","detail":null}]}]}}
        """)
        XCTAssertTrue(chat.state.needsUser)
        XCTAssertEqual(chat.reply, [.resume, .copy, .unknown])
        XCTAssertEqual(chat.question?.items.first?.options.first?.label, "La prima")
    }

    func testAStateOfTheFutureIsNotAnError() throws {
        XCTAssertEqual(try decode([ChatState].self, #"["working","sleeping"]"#), [.working, .closed])
    }

    func testAnyJSON() throws {
        let value = try decode(JSONValue.self, #"{"hour":7,"minute":30,"weekdays":[2,3],"label":"Sveglia","soft":true,"end":null}"#)
        XCTAssertEqual(value["hour"]?.int, 7)
        XCTAssertEqual(value["weekdays"]?.array?.compactMap(\.int), [2, 3])
        XCTAssertEqual(value["label"]?.string, "Sveglia")
        XCTAssertEqual(value["soft"]?.bool, true)
        XCTAssertNil(value["end"])
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(["n": JSONValue.number(7)]), as: UTF8.self), #"{"n":7}"#)
    }

    func testShutdownTimeWithSevenDecimals() throws {
        let status = try decode(PCStatus.self, #"{"hostname":"PC","cpu":12.5,"ram":42,"gpu":null,"streaming":false,"shutdownAt":"2026-12-22T23:10:00.1234567+01:00"}"#)
        XCTAssertNotNil(status.shutdownDate)
    }
}

final class LatestValueSenderTests: XCTestCase {
    private actor Log {
        private(set) var values: [Int] = []
        func add(_ v: Int) { values.append(v) }
    }

    func testTheLastValueAlwaysArrives() async throws {
        let log = Log()
        let sender = LatestValueSender<Int>(gap: .milliseconds(20)) { await log.add($0) }
        await withTaskGroup(of: Void.self) { group in
            for i in 1...50 { group.addTask { await sender.submit(i) } }
        }
        await sender.submit(99)
        let values = await log.values
        XCTAssertEqual(values.last, 99)
        XCTAssertLessThan(values.count, 20)
    }
}
