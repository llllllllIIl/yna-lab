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
        ZStack {
            Backdrop()
            if !on("s") { sections.when(on("o")) { $0.overlay { covered.animation(Theme.Motion.panel, value: router.cover) } } }
            if !on("o"), let cover = router.cover {
                if on("g") {
                    GeometryReader { space in CoverView(cover: cover).frame(width: space.size.width, height: space.size.height) }
                        .transition(.move(edge: .bottom).combined(with: .opacity)).zIndex(1)
                } else if on("p") {
                    Color.purple.overlay { Text("prova") }.transition(.move(edge: .bottom).combined(with: .opacity)).zIndex(1)
                } else if on("q") {
                    CoverView(cover: cover).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { _ in }
                        .transition(.move(edge: .bottom).combined(with: .opacity)).zIndex(1)
                } else {
                    CoverView(cover: cover)
                        .accessibilityHidden(call.isActive && call.isExpanded && cover != .ringing)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .zIndex(cover == .ringing ? 3 : 1)
                }
            }
            if call.isActive, !call.isExpanded, let cover = router.cover, cover != .ringing {
                CallChip().transition(.opacity).zIndex(1.5)
            }
            if call.isActive, call.isExpanded {
                CallScreen()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(2)
            }
            if !on("b") { BannerView().zIndex(4) }
            if poked { Color.clear.frame(width: 1, height: 1) }
        }
        .task { if on("u") { try? await Task.sleep(for: .seconds(2)); poked = true } }
        .when(!on("n")) {
            $0.animation(Theme.Motion.panel, value: router.cover)
              .animation(Theme.Motion.panel, value: call.isExpanded)
              .animation(Theme.Motion.panel, value: call.isActive)
        }
        .sheet(isPresented: Binding(get: { router.settings != nil }, set: { if !$0 { router.settings = nil } })) {
            SettingsView(start: router.settings ?? .home)
                .presentationBackground { Backdrop() }
        }
        .onChange(of: connection.state == .unpaired, initial: true) { _, unpaired in
            if unpaired { router.cover = .pairing }
        }
        .when(!on("d")) { $0.dynamicTypeSize(...DynamicTypeSize.accessibility1) }
        .task { LaunchOptions.sayReady() }
    }

    @State private var poked = false
    private func on(_ letter: Character) -> Bool { (UserDefaults.standard.string(forKey: "probe") ?? "").contains(letter) }
    @ViewBuilder private var covered: some View {
        if let cover = router.cover { CoverView(cover: cover).transition(.move(edge: .bottom).combined(with: .opacity)) }
    }

    private var isCovered: Bool { router.cover != nil || (call.isActive && call.isExpanded) }

    private var sections: some View {
        // On each piece: a piece that says "not hidden" counts more than what is around it.
        ZStack {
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
                if router.showsTabBar, !on("t") { TabBar().transition(.move(edge: .bottom).combined(with: .opacity)) }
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

private extension View {
    @ViewBuilder func when(_ isOn: Bool, _ change: (Self) -> some View) -> some View { if isOn { change(self) } else { self } }
}
