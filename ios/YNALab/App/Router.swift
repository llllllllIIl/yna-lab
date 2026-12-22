import Foundation
import Observation

/// Where the user is.
@MainActor
@Observable
final class Router {
    /// Pages over the Claude tab.
    enum ClaudePage: Hashable {
        case chat(String)
        case notices
    }

    /// What covers the whole screen, tab bar included.
    enum Cover: Hashable {
        case screen(Int)
        case tidy
        case ringing
        case pairing
    }

    var tab: AppTab = .claude {
        didSet { opened.insert(tab) }
    }
    /// Tabs opened at least once stay alive, with their scroll position.
    private(set) var opened: Set<AppTab> = [.claude]
    var claude: [ClaudePage] = []
    var cover: Cover?
    var settings: SettingsPage?
    /// A step that the tab in front completes by itself, like opening its editor.
    private(set) var request: Route?
    /// Changes when the user touches the tab already in front: go back to the top.
    private(set) var topRequests = 0

    /// A chat is read on the whole screen.
    var showsTabBar: Bool { tab != .claude || claude.isEmpty }

    @ObservationIgnored var startCall: (CallKind) -> Void = { _ in }

    func open(_ route: Route) {
        switch route {
        case .tab(let tab):
            leaveCovers()
            self.tab = tab
        case .chat(let id): show(.claude) { claude = [.chat(id)] }
        case .notices: show(.claude) { claude = [.notices] }
        case .call(let kind): startCall(kind)
        case .screen(let index): show(.pc) { cover = .screen(index) }
        case .newAppointment: show(.agenda) { request = route }
        case .newAlarm: show(.alarms) { request = route }
        case .equalizer: show(.music) { request = route }
        case .tidy: show(.photos) { cover = .tidy }
        case .ringing: cover = .ringing
        case .settings(let page): settings = page
        case .pairing: cover = .pairing
        }
    }

    func returnToTop() {
        if tab == .claude { claude = [] }
        topRequests += 1
    }

    /// The tab asks whether this step is for it; true only once.
    func take(_ route: Route) -> Bool {
        guard request == route else { return false }
        request = nil
        return true
    }

    private func show(_ tab: AppTab, then: () -> Void) {
        leaveCovers()
        self.tab = tab
        then()
    }

    private func leaveCovers() {
        cover = nil
        settings = nil
    }
}
