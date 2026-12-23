import SwiftUI

/// The frame of the app: six sections that stay alive, what covers them, and the call above everything.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @Environment(CallCenter.self) private var call
    @Environment(Connection.self) private var connection
    /// Something covers the sections and has finished arriving.
    @State private var isBuried = false

    var body: some View {
        @Bindable var router = router
        // From the corner and not from the centre: a page is measured with no width while it comes in, and with very large
        // text it stayed where that put it, half a screen to the right.
        ZStack(alignment: .topLeading) {
            Backdrop()
            sections
            if let cover = router.cover {
                CoverView(cover: cover)
                    .accessibilityHidden(call.isActive && call.isExpanded && cover != .ringing)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(cover == .ringing ? 3 : 1)
            }
            if call.isActive, !call.isExpanded, let cover = router.cover, cover != .ringing {
                CallChip().transition(.opacity).zIndex(1.5)
            }
            if call.isActive, call.isExpanded {
                CallScreen()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(2)
            }
            BannerView().zIndex(4)
        }
        .animation(Theme.Motion.panel, value: router.cover)
        .animation(Theme.Motion.panel, value: call.isExpanded)
        .animation(Theme.Motion.panel, value: call.isActive)
        .sheet(isPresented: Binding(get: { router.settings != nil }, set: { if !$0 { router.settings = nil } })) {
            SettingsView(start: router.settings ?? .home)
                .presentationBackground { Backdrop() }
        }
        .onChange(of: connection.state == .unpaired, initial: true) { _, unpaired in
            if unpaired { router.cover = .pairing }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .task { LaunchOptions.sayReady() }
    }

    private var isCovered: Bool { router.cover != nil || (call.isActive && call.isExpanded) }

    private var sections: some View {
        // On each piece: a piece that says "not hidden" counts more than what is around it.
        ZStack(alignment: .topLeading) {
            ForEach(AppTab.allCases) { tab in
                if router.opened.contains(tab) {
                    let isInFront = router.tab == tab
                    SectionView(tab: tab)
                        .environment(\.isInFront, isInFront && !isCovered)
                        .opacity(isInFront && !isBuried ? 1 : 0)
                        .allowsHitTesting(isInFront)
                        .accessibilityHidden(!isInFront || isCovered)
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: router.tab)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if call.isActive { CallBar().transition(.move(edge: .bottom).combined(with: .opacity)) }
                if router.showsTabBar { TabBar().transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .accessibilityHidden(isCovered)
        }
        .animation(Theme.Motion.panel, value: router.showsTabBar)
        // What cannot be seen is not drawn either.
        .task(id: isCovered) {
            if isCovered { try? await Task.sleep(for: .milliseconds(600)) }
            if !Task.isCancelled { isBuried = isCovered }
        }
        .ignoresSafeArea(.keyboard, edges: router.showsTabBar ? .bottom : [])
    }
}

private struct SectionView: View {
    let tab: AppTab

    var body: some View {
        switch tab {
        case .claude: ClaudeView()
        case .pc: PCView()
        case .agenda: AgendaView()
        case .alarms: AlarmsView()
        case .music: MusicView()
        case .photos: PhotosView()
        }
    }
}

private struct CoverView: View {
    let cover: Router.Cover

    var body: some View {
        switch cover {
        case .screen(let index): RemoteScreenView(screen: index)
        case .tidy: TidyView()
        case .ringing: RingingView()
        case .pairing: PairingView()
        }
    }
}
