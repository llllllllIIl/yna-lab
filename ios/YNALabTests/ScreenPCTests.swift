import XCTest
@testable import YNALab

final class ScreenPCTests: XCTestCase {
    private func status(cpu: Double, gpu: Double? = 10) -> PCStatus {
        PCStatus(hostname: "PC", cpu: cpu, ram: 50, gpu: gpu, streaming: false, shutdownAt: nil)
    }

    private let start = Date(timeIntervalSinceReferenceDate: 0)

    func testLastMinuteForgetsOlderValues() {
        var minute = LastMinute()
        for i in 0..<60 { minute.add(status(cpu: Double(i)), at: start.addingTimeInterval(Double(i) * 2)) }
        let line = minute.line(.cpu)
        XCTAssertEqual(line.count, 31)
        XCTAssertEqual(line.first?.ago, 60)
        XCTAssertEqual(line.last?.value ?? 0, 0.59, accuracy: 0.001)
        // A pause breaks the line.
        minute.add(status(cpu: 5), at: start.addingTimeInterval(200))
        XCTAssertEqual(minute.line(.cpu).count, 1)
    }

    func testNearlyFullOnlyAfterHalfAMinute() {
        var minute = LastMinute()
        for i in 0..<15 { minute.add(status(cpu: 97), at: start.addingTimeInterval(Double(i) * 2)) }
        XCTAssertFalse(minute.isNearlyFull(.cpu))
        for i in 15..<18 { minute.add(status(cpu: 99), at: start.addingTimeInterval(Double(i) * 2)) }
        XCTAssertTrue(minute.isNearlyFull(.cpu))
        minute.add(status(cpu: 60), at: start.addingTimeInterval(36))
        XCTAssertFalse(minute.isNearlyFull(.cpu))
        XCTAssertFalse(minute.isNearlyFull(.ram))
    }

    func testMissingGraphicsCard() {
        XCTAssertNil(Load.gpu.value(in: status(cpu: 1, gpu: nil)))
        XCTAssertEqual(Load.cpu.value(in: status(cpu: 130)), 1)
    }

    @MainActor
    func testWordsForTheWait() {
        func wait(_ minutes: Double) -> String { PCModel.wait(until: start.addingTimeInterval(minutes * 60), from: start) }
        XCTAssertEqual(wait(14.2), "tra 14 minuti")
        XCTAssertEqual(wait(1), "tra un minuto")
        XCTAssertEqual(wait(0.3), "tra meno di un minuto")
        XCTAssertEqual(wait(60), "tra un'ora")
        XCTAssertEqual(wait(95), "tra un'ora e 35 minuti")
    }

    func testSameNetwork() throws {
        func net(_ address: String, _ mask: String) throws -> PCChecks.Net {
            PCChecks.Net(address: try XCTUnwrap(PCChecks.ipv4(address)), mask: try XCTUnwrap(PCChecks.ipv4(mask)))
        }
        let home = try net("192.168.1.20", "255.255.255.0"), tailscale = try net("100.70.0.4", "255.255.255.255")
        XCTAssertTrue(PCChecks.isReachable("192.168.1.9", from: [home]))
        XCTAssertFalse(PCChecks.isReachable("192.168.2.9", from: [home]))
        XCTAssertFalse(PCChecks.isReachable("100.90.1.1", from: [home]))
        XCTAssertTrue(PCChecks.isReachable("100.90.1.1", from: [home, tailscale]))
        XCTAssertFalse(PCChecks.isReachable("pc-casa.local", from: [home]))
    }
}
