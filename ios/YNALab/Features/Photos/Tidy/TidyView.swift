import SwiftUI

/// One photo after the other: left to delete, right to keep. It is a layer of the app and not a page, so that no gesture
/// of the system wants the same movement as the card.
struct TidyView: View {
    @Environment(PhotosModel.self) private var photos
    @Environment(Router.self) private var router

    var body: some View {
        ZStack {
            Backdrop()
            if let session = photos.session {
                TidyPage(session: session, close: close).id(session.scope)
            } else {
                VStack(spacing: 0) {
                    HStack {
                        CloseKey(action: close)
                        Spacer()
                    }
                    .padding(.horizontal, Theme.margin)
                    Spacer(minLength: 0)
                    if photos.phase == .ready {
                        EmptyNote(glyph: .photos, title: "Non ci sono foto", text: "Quando ne scatti una la trovi qui.", key: "Torna alle foto", action: close)
                    } else if photos.access.canRead {
                        VStack(spacing: 16) {
                            LoadingBlock().frame(maxHeight: 420).modifier(CrossingLight()).padding(.horizontal, 32)
                            Text(photos.countingText ?? "Apro le foto").type(.secondary).foregroundStyle(Theme.text2)
                        }
                    } else {
                        AccessNote()
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .task(id: photos.access) {
            await photos.opened()
            if photos.session == nil { photos.tidy() }
        }
        .onAppear { photos.enter() }
        .onDisappear { photos.leave() }
    }

    private func close() { router.cover = nil }
}

private struct CloseKey: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Icon(.close, size: 22).frame(width: 44, height: 44) }
            .buttonStyle(KeyStyle(height: 44, radius: Theme.Radius.icon))
            .accessibilityLabel("Chiudi")
            .accessibilityIdentifier("close")
    }
}

private struct TidyPage: View {
    /// A photo on the whole screen, and where its card was.
    struct Opened: Equatable {
        let item: PhotoItem
        let place: CGRect
    }

    let session: TidySession
    let close: () -> Void
    @Environment(PhotosModel.self) private var photos
    @Environment(CallCenter.self) private var call
    @Environment(\.scenePhase) private var scenePhase
    @State private var opened: Opened?
    @State private var showsBin = false

    var body: some View {
        GeometryReader { space in
            ZStack {
                VStack(spacing: 0) {
                    header.padding(.horizontal, Theme.margin)
                    if photos.access == .limited { LimitedPanel().padding(.horizontal, Theme.margin).padding(.top, 10) }
                    if session.isFinished {
                        FinishedNote(session: session, openBin: { show(bin: true) }, close: close)
                    } else {
                        DeckView(session: session, hidden: opened?.item.id, tapped: touched)
                            .padding(.top, 14)
                            .zIndex(1)
                        TidyCaption(session: session, isFirstTime: photos.isFirstTime, explainsTheBin: photos.explainsTheBin).padding(.top, 10)
                    }
                    FilmStrip(session: session).padding(.top, 11)
                    DecisionKeys(session: session).padding(.top, 22).padding(.horizontal, Theme.margin)
                }
                // The iPhones with a key at the bottom have no free area there.
                .padding(.bottom, space.safeAreaInsets.bottom == 0 ? 16 : 0)
                .accessibilityHidden(opened != nil || showsBin)
                if showsBin {
                    BinView { show(bin: false) }
                        .background { Backdrop() }
                        .transition(.move(edge: .trailing))
                        .zIndex(2)
                }
                if let opened {
                    PhotoViewer(item: opened.item, place: opened.place, image: session.media(opened.item.id).image) { self.opened = nil }
                        .zIndex(3)
                }
            }
        }
        .animation(Theme.Motion.panel, value: showsBin)
        .animation(.easeOut(duration: 0.25), value: session.isFinished)
        .task(id: session.current?.id) { await play() }
        .onChange(of: isCovered, initial: true) { _, on in session.video.hold(on) }
        .onChange(of: session.isFinished) { _, isDone in if isDone { Haptics.success() } }
        .task { await perform(LaunchOptions.step) }
    }

    /// Something else is in front of the card: its video waits.
    private var isCovered: Bool { opened != nil || showsBin || (call.isActive && call.isExpanded) || scenePhase != .active }

    private var header: some View {
        HStack(spacing: 12) {
            CloseKey(action: close)
            VStack(alignment: .leading, spacing: 0) {
                if let item = session.current {
                    Text(PhotoText.day(item.date)).type(.subheading).foregroundStyle(Theme.text)
                    if let details = details(item) { Text(details).type(.note).foregroundStyle(Theme.text2) }
                } else {
                    Text(session.scope.title).type(.subheading).foregroundStyle(Theme.text)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            BinKey(count: photos.binCount) { show(bin: true) }
        }
        .frame(minHeight: 44)
    }

    private func details(_ item: PhotoItem) -> String? {
        let parts = [item.date.map { "Ore \(PhotoText.hour($0))" }, photos.sizes[item.id].map { "circa \(PhotoText.size($0))" }].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private func show(bin: Bool) { showsBin = bin }

    private func touched(_ card: CardNode, _ place: CGRect) {
        if card.item.isVideo {
            session.video.togglePause()
        } else if card.media.image != nil {
            opened = Opened(item: card.item, place: place)
        }
    }

    /// A video begins when its card has been in front for a moment: going fast through many does not start any.
    private func play() async {
        session.live.stop()
        guard let item = session.current, item.isVideo else { return session.video.stop() }
        try? await Task.sleep(for: .milliseconds(250))
        if !Task.isCancelled { session.video.start(item) }
    }

    /// Moments that need a finger, for the automatic pictures.
    private func perform(_ step: String?) async {
        guard let step else { return }
        let engine = session.engine
        while engine.front?.media.image == nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(700))
        func hold(_ x: CGFloat, _ y: CGFloat) {
            engine.dragBegan(at: CGPoint(x: engine.table.size.width * 0.6, y: engine.table.size.height * 0.3), translation: .zero)
            engine.dragMoved(CGPoint(x: x, y: y))
        }
        switch step {
        case "delete": hold(-135, 14)
        case "keep": hold(80, 24)
        case "love": hold(12, -136)
        case "locked": hold(-220, 6)
        case "next": engine.press(.right)
        case "bin": show(bin: true)
        case "open": if let front = engine.front { touched(front, CGRect(x: 16, y: 180, width: 370, height: 480)) }
        case "finish":
            while !session.isFinished {
                engine.press(session.number % 3 == 0 ? .left : .right)
                try? await Task.sleep(for: .milliseconds(240))
            }
        default: break
        }
    }
}

/// Where the user has arrived; while pulling, what letting go would do.
private struct TidyCaption: View {
    let session: TidySession
    let isFirstTime: Bool
    let explainsTheBin: Bool

    var body: some View {
        let engine = session.engine
        Group {
            if let refusal = engine.refusal {
                Text(refusal == .cannotDelete ? "Non si può eliminare" : "Prima deve vedersi").foregroundStyle(Color(hex: 0xFF9DB3))
            } else if engine.armed == .left {
                Text("Lascia per eliminare").foregroundStyle(Color(hex: 0xFF9DB3))
            } else if engine.armed == .right {
                Text("Lascia per tenere").foregroundStyle(Color(hex: 0xCDEEFF))
            } else if engine.armed == .up {
                Text("Preferita e tenuta").foregroundStyle(Color(hex: 0xCDEEFF))
            } else if explainsTheBin {
                Text(PhotoText.binNotice).foregroundStyle(Theme.text)
            } else if isFirstTime {
                Text("Scorri a sinistra per eliminare, a destra per tenere").foregroundStyle(Theme.text2)
            } else {
                Text("\(session.scope.title), \(Text(PhotoText.count(session.number)).bold().foregroundStyle(Theme.text)) di \(PhotoText.count(session.total))")
                    .foregroundStyle(Theme.text2)
            }
        }
        .type(engine.armed == .none && engine.refusal == nil ? .body : .strong)
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .padding(.horizontal, Theme.margin)
        .frame(maxWidth: .infinity, minHeight: 24)
        .accessibilityHidden(true)
    }
}

/// The last photo of the group was decided.
private struct FinishedNote: View {
    let session: TidySession
    let openBin: () -> Void
    let close: () -> Void
    @Environment(PhotosModel.self) private var photos

    var body: some View {
        let next = photos.next(after: session.scope)
        let waiting = session.binned
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            if waiting.isEmpty, session.freedBytes > 0 {
                let size = PhotoText.sizeParts(session.freedBytes)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(size.number).type(.numeral(56)).foregroundStyle(Theme.text)
                    Text(size.unit).fontWeight(.medium).type(.numeral(24)).foregroundStyle(Theme.text2)
                }
            } else {
                Icon(.check, size: 52).foregroundStyle(Theme.light).padding(.bottom, 8)
            }
            Text("\(session.scope.title) è a posto").type(.subheading).foregroundStyle(Theme.text)
            Text(result(waiting)).type(.secondary).foregroundStyle(Theme.text2)
            VStack(spacing: 10) {
                if !waiting.isEmpty {
                    Button(action: openBin) { KeyLabel("Guarda il cestino", .trash) }.buttonStyle(.key(.lit))
                }
                if let next {
                    Button { photos.tidy(next.scope) } label: { KeyLabel(name(next.scope)) }.buttonStyle(.key(waiting.isEmpty ? .lit : .normal))
                } else {
                    Button(action: close) { KeyLabel("Torna alle foto") }.buttonStyle(.key(waiting.isEmpty ? .lit : .normal))
                }
            }
            .frame(maxWidth: 300)
            .padding(.top, 14)
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
    }

    private func name(_ scope: TidyScope) -> String {
        guard case .month(let key) = scope else { return "Passa a \(scope.title.lowercased())" }
        return "Passa a \(key.name)"
    }

    private func result(_ waiting: [String]) -> String {
        let total = "\(PhotoText.count(session.total)) \(session.total == 1 ? "foto vista" : "foto viste")"
        if !waiting.isEmpty {
            let bytes = waiting.reduce(Int64(0)) { $0 + (photos.sizes[$1] ?? 0) }
            let size = bytes > 0 ? ", circa \(PhotoText.size(bytes))" : ""
            return "\(total). Nel cestino \(waiting.count == 1 ? "c'è 1 elemento" : "ci sono \(PhotoText.count(waiting.count)) elementi")\(size)."
        }
        if session.freedBytes > 0 { return "Hai liberato circa \(PhotoText.size(session.freedBytes)) su \(PhotoText.count(session.total)) foto." }
        return "\(total), le hai tenute tutte."
    }
}
