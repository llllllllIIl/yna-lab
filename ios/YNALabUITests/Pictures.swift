import XCTest

extension XCTestCase {
    /// Starts the app against the pretend PC of ios/Demo, which begins again from its usual state.
    @MainActor
    func launchDemo(open: String? = nil, step: String? = nil, scenario: String = "normal") -> XCUIApplication {
        startPC(scenario)
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-AppleLanguages", "(it)", "-AppleLocale", "it_IT"]
        if let open { app.launchArguments += ["-open", open] }
        if let step { app.launchArguments += ["-step", step] }
        app.launch()
        return app
    }

    /// By hand: it waits for the answer, so the app starts after it.
    private func startPC(_ scenario: String) {
        var input: InputStream?, output: OutputStream?
        Stream.getStreamsToHost(withName: "127.0.0.1", port: 8765, inputStream: &input, outputStream: &output)
        guard let input, let output else { return }
        input.open()
        output.open()
        let body = "{\"scenario\":\"\(scenario)\"}"
        let request = Array("POST /demo HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8)
        _ = output.write(request, maxLength: request.count)
        var answer = [UInt8](repeating: 0, count: 256)
        _ = input.read(&answer, maxLength: answer.count)
        input.close()
        output.close()
    }

    /// Keeps a picture of the screen, also on disk when ios/Demo/gestures.sh asks for it.
    @MainActor
    func picture(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["PICTURES"] {
            try? shot.pngRepresentation.write(to: URL(filePath: folder).appending(path: "\(name).png"))
        }
    }

    /// A touch while the page is still coming in is lost: then once more. A finger only knows the place, so when XCUITest
    /// says that a page behind is in the way, the place is touched.
    @MainActor
    func tap(_ key: XCUIElement, until result: XCUIElement) {
        for turn in 0..<3 where !result.exists {
            if key.isHittable { key.tap() } else if turn > 0 { key.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            _ = result.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(result.exists)
    }
}

extension XCUIElementQuery {
    /// The tests also find what a page covers, hidden from VoiceOver or not: the one in front is drawn last.
    @MainActor var front: XCUIElement { element(boundBy: max(0, count - 1)) }
}

/// When something is wrong, what was on the screen at that moment is kept.
class AppTestCase: XCTestCase {
    override func record(_ issue: XCTIssue) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                picture("failed-" + name.filter { $0.isLetter || $0.isNumber })
                print(XCUIApplication().debugDescription)
            }
        }
        super.record(issue)
    }
}
