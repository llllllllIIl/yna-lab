import XCTest
@testable import YNALab

@MainActor
final class PairingTests: XCTestCase {
    private let link = PairingLink(text: "ynalab://pair?v=1&id=abc&name=PC-Casa&code=123456&p=8765&h=192.168.1.20&h=100.101.102.103")!
    private var asked: [(hosts: [String], code: String, id: String?)] = []

    private func start(_ address: String = "", answer: @escaping () throws -> String = { "PC-Casa" }) -> Pairing {
        Pairing(address: address) { [weak self] hosts, code, id in
            self?.asked.append((hosts.map(\.host), code, id))
            return try answer()
        }
    }

    private func settle(_ pairing: Pairing) async {
        for _ in 0..<100 where pairing.isJoining { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testACodeReadWaitsForAYes() async {
        let pairing = start()
        pairing.read(link)
        XCTAssertEqual(pairing.step, .found(link))
        XCTAssertTrue(asked.isEmpty)
        pairing.joinFound()
        await settle(pairing)
        XCTAssertEqual(pairing.step, .joined(name: "PC-Casa"))
        XCTAssertEqual(asked.first?.hosts, ["192.168.1.20", "100.101.102.103"])
        XCTAssertEqual(asked.first?.id, "abc")
    }

    func testTheSixthDigitStarts() async {
        let pairing = start("192.168.1.20")
        for digits in ["1", "12", "123", "1234", "12345"] { pairing.code = digits }
        XCTAssertFalse(pairing.isJoining)
        pairing.code = "123456"
        await settle(pairing)
        XCTAssertEqual(asked.map(\.code), ["123456"])
        XCTAssertNil(asked.first?.id)
    }

    func testAPastedCodeIsCleaned() async {
        let pairing = start("pc-casa")
        pairing.code = " 123 456 7"
        XCTAssertEqual(pairing.code, "123456")
        await settle(pairing)
        XCTAssertEqual(asked.count, 1)
    }

    func testAWrongCodeIsToldAndForgottenAtTheNextDigit() async {
        let pairing = start("192.168.1.20") { throw BridgeError.wrongCode }
        pairing.code = "654321"
        await settle(pairing)
        guard case .code = pairing.problem else { return XCTFail("\(String(describing: pairing.problem))") }
        XCTAssertEqual(pairing.step, .reading)
        pairing.code = "65432"
        XCTAssertNil(pairing.problem)
    }

    func testAnAddressThatIsNotOne() {
        let pairing = start("192.168.1.20 cucina")
        pairing.code = "123456"
        guard case .address = pairing.problem else { return XCTFail() }
        XCTAssertTrue(asked.isEmpty)
    }

    func testProblems() {
        XCTAssertEqual(Pairing.problem(of: BridgeError.localNetworkDenied), .localNetwork)
        XCTAssertEqual(Pairing.problem(of: BridgeError.refused("Troppi codici")), .other("Troppi codici"))
        guard case .address = Pairing.problem(of: BridgeError.offline) else { return XCTFail() }
    }

    func testTheHomeNetworkIsPreferredToTailscale() {
        let home = PCAddress(address: HostAddress(host: "192.168.1.20"), kind: .lan), far = PCAddress(address: HostAddress(host: "100.101.102.103"), kind: .tailscale)
        let typed = PCAddress(address: HostAddress(host: "pc-casa"), kind: .manual)
        XCTAssertEqual(PCAddress.faster(than: far, in: [far, home, typed]), [home])
        XCTAssertEqual(PCAddress.faster(than: typed, in: [far, home, typed]), [home])
        XCTAssertEqual(PCAddress.faster(than: home, in: [far, home, typed]), [])
    }
}

@MainActor
final class UpdateTests: XCTestCase {
    private let source = Data("""
    {"name":"YNA Lab","apps":[{"bundleIdentifier":"com.ynalab.app","versions":[
      {"version":"2.0.58","buildVersion":"58","localizedDescription":"Più veloce"},{"version":"2.0.57","buildVersion":"57"}]}]}
    """.utf8)

    func testOnlyANewerOneIsAnUpdate() {
        XCTAssertEqual(Updates.newer(in: source, than: 57), Updates.Update(version: "2.0.58", notes: "Più veloce"))
        XCTAssertNil(Updates.newer(in: source, than: 58))
        XCTAssertNil(Updates.newer(in: Data("<html>".utf8), than: 1))
    }

    func testItLooksEverySixHours() async {
        let name = "test-\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        let source = self.source
        let updates = Updates(defaults: defaults, build: 57) { _ in source }
        await updates.lookNowAndThen()
        XCTAssertEqual(updates.available?.version, "2.0.58")
        let again = Updates(defaults: defaults, build: 57) { _ in source }
        await again.lookNowAndThen()
        XCTAssertEqual(again.check, .never)
        XCTAssertEqual(again.available?.version, "2.0.58", "found before the app was closed")
        XCTAssertNil(Updates(defaults: defaults, build: 58) { _ in source }.available, "installed meanwhile")
    }

    func testAFailureIsSilent() async {
        let updates = Updates(defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!, build: 57) { _ in throw URLError(.notConnectedToInternet) }
        await updates.look()
        XCTAssertEqual(updates.check, .failed)
        XCTAssertNil(updates.available)
    }

    func testTheEndOfTheSignature() {
        let profile = Data([0x30, 0x82, 0x00, 0xFF]) + Data("""
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>ExpirationDate</key><date>2026-12-30T07:41:00Z</date></dict></plist>
        """.utf8) + Data([0xA0, 0x82, 0xFE])
        XCTAssertEqual(Signature.end(in: profile), ISO8601DateFormatter().date(from: "2026-12-30T07:41:00Z"))
        XCTAssertNil(Signature.end(in: Data([1, 2, 3])))
    }

    func testNews() {
        XCTAssertEqual(News.lines("# Novità\n\n- Prima cosa.\n- Seconda cosa. \ntesto\n---\n- Vecchia."), ["Prima cosa.", "Seconda cosa."])
        XCTAssertFalse(News.items.isEmpty, "NOVITA.md is in the app")
    }
}
