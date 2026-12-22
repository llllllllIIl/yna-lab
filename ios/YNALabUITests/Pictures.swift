import XCTest

extension XCTestCase {
    /// Starts the app against the pretend PC of ios/Demo.
    @MainActor
    func launchDemo(open: String? = nil, step: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-AppleLanguages", "(it)", "-AppleLocale", "it_IT"]
        if let open { app.launchArguments += ["-open", open] }
        if let step { app.launchArguments += ["-step", step] }
        app.launch()
        return app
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
}
