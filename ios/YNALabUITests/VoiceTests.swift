import XCTest

/// Whole calls with the pretend PC: the user's words come from `-step say:…`, what counts is what the PC receives.
final class VoiceTests: AppTestCase {
    private let pc = URL(string: "http://127.0.0.1:8765")!

    override func setUp() async throws {
        continueAfterFailure = false
        var request = URLRequest(url: pc.appending(path: "demo"))
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"scenario":"normal"}"#.utf8)
        _ = try await URLSession.shared.data(for: request)
    }

    private func received() async throws -> [[String: Any]] {
        let (data, _) = try await URLSession.shared.data(from: pc.appending(path: "demo/call"))
        return try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
    }

    /// Waits until the PC has received something like this.
    @discardableResult
    private func wait(_ what: String, _ limit: Double = 40, for found: ([String: Any]) -> Bool) async throws -> [[String: Any]] {
        let end = Date().addingTimeInterval(limit)
        while Date() < end {
            let all = try await received()
            if all.contains(where: found) { return all }
            try await Task.sleep(for: .milliseconds(300))
        }
        let kinds = try await received().map { "\($0["type"] ?? "?") \($0["text"] ?? "")" }
        XCTFail("\(what) did not arrive; the PC received: \(kinds)")
        return []
    }

    private func says(_ text: String) -> ([String: Any]) -> Bool { { $0["type"] as? String == "say" && $0["text"] as? String == text } }
    private func answers(_ allow: Bool) -> ([String: Any]) -> Bool { { $0["type"] as? String == "permission_response" && $0["allow"] as? Bool == allow } }

    @MainActor
    func testAWholeCallByVoice() async throws {
        _ = launchDemo(open: "call/pc", step: "say:Il_PC_è_lento;sì;grazie")
        let hello = try await wait("hello") { $0["type"] as? String == "hello" }[0]
        XCTAssertEqual(hello["v"] as? Int, 2)
        XCTAssertEqual(hello["mode"] as? String, "pc")
        XCTAssertEqual((hello["context"] as? [String: Any])?["view"] as? String, "pc")
        try await wait("the first sentence", for: says("Il PC è lento"))
        picture("voice-call-asks")
        let all = try await wait("the yes", for: answers(true))
        XCTAssertFalse(all.contains(where: says("sì")), "a yes to a question is not a sentence for Claude")
        try await wait("the last sentence", for: says("grazie"))
    }

    @MainActor
    func testANoIsANo() async throws {
        _ = launchDemo(open: "call/pc", step: "say:Il_PC_è_lento;no_grazie")
        let all = try await wait("the no", for: answers(false))
        XCTAssertFalse(all.contains(where: answers(true)))
    }

    @MainActor
    func testTalkingOverClaude() async throws {
        _ = launchDemo(open: "call/pc", step: "say:Raccontami_una_storia;!aspetta_dimmi_cosa_vedi;grazie")
        let all = try await wait("the new sentence", for: says("aspetta dimmi cosa vedi"))
        XCTAssertTrue(all.contains { $0["type"] as? String == "interrupt" })
        try await wait("the conversation goes on", for: says("grazie"))
    }

    @MainActor
    func testACallSurvivesADrop() async throws {
        _ = launchDemo(open: "call/pc", step: "say:Il_PC_è_lento;sì;grazie")
        try await wait("the first sentence", for: says("Il PC è lento"))
        var drop = URLRequest(url: pc.appending(path: "demo/call/drop"))
        drop.httpMethod = "POST"
        _ = try await URLSession.shared.data(for: drop)
        let all = try await wait("the last sentence", 60, for: says("grazie"))
        let hellos = all.filter { $0["type"] as? String == "hello" }
        XCTAssertGreaterThanOrEqual(hellos.count, 2)
        XCTAssertEqual(Set(hellos.compactMap { $0["callId"] as? String }).count, 1, "the same call")
        XCTAssertGreaterThan(hellos.last?["lastSeq"] as? Int ?? 0, 0)
        XCTAssertEqual(all.filter(says("Il PC è lento")).count, 1)
        XCTAssertEqual(all.filter(answers(true)).count, 1)
    }

    @MainActor
    func testClaudeUsesThePhone() async throws {
        let app = launchDemo(open: "call/pc", step: "say:Portami_alle_sveglie")
        let all = try await wait("the result") { $0["type"] as? String == "phone_result" }
        XCTAssertEqual(all.last { $0["type"] as? String == "phone_result" }?["ok"] as? Bool, true)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 1))
    }

    @MainActor
    func testClaudeHangsUp() async throws {
        let app = launchDemo(open: "call/pc", step: "say:A_dopo")
        XCTAssertTrue(app.staticTexts["Chiamata finita"].waitForExistence(timeout: 30))
        picture("voice-call-over")
    }

    @MainActor
    func testTheMorningCall() async throws {
        _ = launchDemo(open: "call/briefing", step: "say:grazie")
        let all = try await wait("the user after the briefing", 60, for: says("grazie"))
        XCTAssertEqual(all.first?["mode"] as? String, "briefing")
    }
}
