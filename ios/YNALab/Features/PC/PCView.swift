import SwiftUI

/// The page of the PC: its monitors, how it is doing, and what can be done to it from the phone.
struct PCView: View {
    @Environment(PCModel.self) private var pc
    @Environment(Connection.self) private var connection
    @Environment(Router.self) private var router
    @Environment(MusicModel.self) private var music
    @Environment(\.isInFront) private var isInFront
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var front = 0
    @State private var sheet: Sheet?

    enum Sheet: Identifiable {
        case shutdown, sleep, load(Load)

        var id: String {
            switch self {
            case .shutdown: "shutdown"
            case .sleep: "sleep"
            case .load(let load): load.rawValue
            }
        }
    }

    var body: some View {
        GeometryReader { space in
            let height = space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        SectionHeader(connection.pcName ?? "Il tuo PC", status: status, light: connection.isOnline ? .on : isLost ? .problem : .none) {
                            IconKey(.settings, "Impostazioni del PC") { router.open(.settings(.connection)) }
                        }
                        .id("top")
                        content(height, width: space.size.width - Theme.margin * 2)
                            .padding(.horizontal, Theme.margin)
                            .padding(.bottom, 24)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: router.topRequests) {
                    if router.tab == .pc { withAnimation(Theme.Motion.panel) { scroller.scrollTo("top", anchor: .top) } }
                }
            }
        }
        .page()
        .task(id: isInFront) { if isInFront { await pc.follow() } }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .shutdown: ShutdownSheet()
            case .sleep: SleepSheet()
            case .load(let load): LoadSheet(load: load)
            }
        }
        .onAppear(perform: showStep)
    }

    @ViewBuilder
    private func content(_ height: CGFloat, width: CGFloat) -> some View {
        let isThere = connection.isOnline || connection.state == .reconnecting
        VStack(alignment: .leading, spacing: 0) {
            if isThere, let date = pc.shutdownAt {
                ShutdownPanel(date: date).padding(.bottom, 14)
                    .transition(.opacity.combined(with: .offset(y: -12)))
            }
            // Always the same view, so that its light can go out and come back.
            MonitorsView(front: $front, width: width, open: connection.isOnline ? { router.open(.screen($0)) } : nil)
            switch connection.state {
            case .online, .reconnecting: controls(height, width: width)
            case .offline where !connection.localNetworkDenied: PCMissing()
            default: PCStateCard().padding(.top, 20)
            }
        }
        .animation(Theme.Motion.panel, value: pc.shutdownAt)
        .onChange(of: pc.screens, initial: true) { _, screens in
            if !screens.isEmpty, !screens.contains(where: { $0.index == front }) { front = screens[0].index }
        }
    }

    private func controls(_ height: CGFloat, width: CGFloat) -> some View {
        // Shorter phones, and the row of the shutdown, take their room from the empty space.
        let isTight = height < 850 || pc.shutdownAt != nil
        let names = pc.screens.map { (value: $0.index, title: pc.screens.count > 2 ? "\($0.index + 1)" : "Schermo \($0.index + 1)") }
        return VStack(alignment: .leading, spacing: 0) {
            let isLarge = typeSize > .xLarge
            let row = isLarge ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            row {
                if names.count > 1 {
                    Segments(names, selection: $front).frame(width: isLarge ? width : (width * 0.56).rounded())
                }
                Button { router.open(.screen(front)) } label: { KeyLabel("Usa il PC", .expand) }
                    .buttonStyle(.key(.lit, height: 44))
            }
            .padding(.top, 14)
            LoadRow { sheet = .load($0) }
                .padding(.top, isTight ? 16 : 24)
            PCOrders { sheet = $0 }
                .padding(.top, isTight ? 4 : 22)
            PCSoundPanel(showsVolume: height >= 820 || height < 780)
                .padding(.top, isTight ? 10 : 16)
        }
        .disabled(!connection.isOnline)
    }

    private var isLost: Bool {
        if case .offline = connection.state { return true }
        return false
    }

    private var status: String {
        switch connection.state {
        case .online: connection.latencyMs.map { "Acceso, risponde in \($0) ms" } ?? "Acceso"
        case .reconnecting: "Lo cerco di nuovo…"
        case .searching: "Lo cerco…"
        case .offline: "Non risponde"
        case .unpaired: "Nessun PC collegato"
        case .needsRepair: "Va collegato di nuovo"
        case .outdatedPC: "Il suo programma è da aggiornare"
        }
    }

    /// The states that need a finger, for the automatic pictures.
    private func showStep() {
        switch LaunchOptions.step {
        case "shutdown-sheet": sheet = .shutdown
        case "sleep-sheet": sheet = .sleep
        case "load-sheet": sheet = .load(.cpu) // its line grows while one looks
        case "second-monitor": front = 1
        case "listening": music.listen(true)
        default: break
        }
    }
}
