import Foundation
import Observation

/// Where the user is.
@MainActor
@Observable
final class Router {
    // Pages opened inside a section; while there is one the tab bar is hidden.
    enum ClaudePage: Hashable {
        case chat(String)
        case notices
    }

    enum MusicPage: Hashable { case equalizer }

    enum PhotosPage: Hashable { case bin }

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
    var music: [MusicPage] = []
    var photos: [PhotosPage] = []
    var cover: Cover?
    var settings: SettingsPage?
    /// A step that the tab in front completes by itself, like opening its editor.
    private(set) var request: Route?
    /// Changes when the user touches the tab already in front: go back to the top.
    private(set) var topRequests = 0

    var showsTabBar: Bool {
        switch tab {
        case .claude: claude.isEmpty
        case .music: music.isEmpty
        case .photos: photos.isEmpty
        case .pc, .agenda, .alarms: true
        }
    }

    @ObservationIgnored var startCall: (CallKind) -> Void = { _ in }

    func open(_ route: Route) {
        switch route {
        case .tab(let tab): show(tab) {}
        case .chat(let id): show(.claude) { claude = [.chat(id)] }
        case .notices: show(.claude) { claude = [.notices] }
        case .call(let kind):
            settings = nil
            startCall(kind)
        case .screen(let index): show(.pc) { cover = .screen(index) }
        case .newAppointment: show(.agenda) { request = route }
        case .newAlarm: show(.alarms) { request = route }
        case .equalizer: show(.music) { music = [.equalizer] }
        case .tidy: show(.photos) { cover = .tidy }
        case .bin: show(.photos) { photos = [.bin] }
        case .ringing:
            settings = nil
            cover = .ringing
        case .settings(let page): settings = page
        case .pairing:
            settings = nil
            cover = .pairing
        }
    }

    func returnToTop() {
        topRequests += 1
    }

    /// The tab asks whether this step is for it; true only once.
    func take(_ route: Route) -> Bool {
        guard request == route else { return false }
        request = nil
        return true
    }

    private func show(_ tab: AppTab, then: () -> Void) {
        cover = nil
        settings = nil
        claude = []
        music = []
        photos = []
        self.tab = tab
        then()
    }
}
