import Foundation

/// How the automatic pictures start the app in the simulator (ios/Demo/screens.sh). On an iPhone everything here is off.
enum LaunchOptions {
    /// The pretend PC of ios/Demo, sample appointments, clock at 9:41.
    static let demo = flag("demo")
    /// Where to go at the start: a path understood by `Route`.
    static let open = text("open")
    /// Something to do there, understood by the screen itself: a sentence to say, a tab of the page, a state to show.
    static let step = text("step")
    /// How the PC is: "off" (it does not answer) or "none" (never paired). Normally it is there.
    static let pc = text("pc")

    /// Tells the script that the first page is on screen, so that it does not photograph a slow start.
    static func sayReady() {
        guard demo else { return }
        try? Data().write(to: URL.temporaryDirectory.appending(path: "ready"))
    }

    private static func flag(_ name: String) -> Bool {
        #if targetEnvironment(simulator)
        UserDefaults.standard.bool(forKey: name)
        #else
        false
        #endif
    }

    private static func text(_ name: String) -> String? {
        #if targetEnvironment(simulator)
        demo ? UserDefaults.standard.string(forKey: name) : nil
        #else
        nil
        #endif
    }
}
