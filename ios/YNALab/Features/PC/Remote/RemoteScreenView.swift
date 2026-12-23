import SwiftUI

/// The PC in the hand: its picture with a real pointer, the mouse, the wheel and the keyboard. It turns with the phone.
struct RemoteScreenView: View {
    @Environment(PCModel.self) private var pc
    @Environment(Router.self) private var router
    @Environment(CallCenter.self) private var call
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var remote = RemoteScreen(connection: AppModel.shared.connection)
    @State private var turner = ScreenTurner()
    @State private var screen: Int
    @State private var isFull = false
    @State private var isTyping = false
    /// Upper edge of the iPhone's keyboard, when it is open.
    @State private var keyboardTop: CGFloat?
    /// The instructions of the pad go away for good after the third time it is used.
    @AppStorage("padUses") private var padUses = 0

    init(screen: Int) { _screen = State(initialValue: screen) }

    private var hand: RemoteHand { remote.hand }
    /// Somebody can see it: the app is open and the call is not over it.
    private var isSeen: Bool { scenePhase != .background && !(call.isActive && call.isExpanded) }

    var body: some View {
        GeometryReader { space in
            let layout = layout(space)
            ZStack(alignment: .topLeading) {
                picture(layout)
                // The keys have a fixed place: their words grow only as far as they stay whole.
                Group {
                    if layout.isLandscape { landscape(layout) } else { upright(layout) }
                }
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                row(layout).place(layout.row)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .opacity(isRowHidden(layout) ? 0 : 1)
                    .allowsHitTesting(!isRowHidden(layout))
                    .accessibilityHidden(isRowHidden(layout))
            }
            .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
            .offset(x: -space.safeAreaInsets.leading, y: -space.safeAreaInsets.top)
            .animation(reduceMotion ? nil : Theme.Motion.panel, value: isFull)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                withAnimation(.easeOut(duration: 0.25)) { keyboardTop = frame.minY < layout.size.height - 20 && frame.height > 80 ? frame.minY : nil }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(.easeOut(duration: 0.25)) { keyboardTop = nil }
            }
            .statusBarHidden(layout.isLandscape)
        }
        .ignoresSafeArea(.keyboard)
        .background { Backdrop() }
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)
        .onAppear {
            hand.wantsKeyboard = { isTyping.toggle() }
            showStep()
        }
        .onChange(of: isSeen, initial: true) { _, seen in seen ? begin() : pause() }
        .onChange(of: scenePhase) { _, phase in
            // Control Centre, a phone call: the picture goes on, but nothing stays pressed.
            if phase == .inactive { hand.letGo() }
        }
        .onDisappear(perform: pause)
        .onChange(of: hand.hasUsedPad) { padUses += 1 }
    }

    private func layout(_ space: GeometryProxy) -> ScreenLayout {
        let edges = space.safeAreaInsets
        let size = CGSize(width: space.size.width + edges.leading + edges.trailing, height: space.size.height + edges.top + edges.bottom)
        return ScreenLayout(size: size, top: edges.top, bottom: edges.bottom, side: max(edges.leading, edges.trailing),
                            keyboard: keyboardTop.map { max(0, size.height - $0) } ?? 0, isFull: isFull, isMirrored: turner.isMirrored,
                            proportions: remote.proportions)
    }

    // MARK: Life

    private func begin() {
        turner.begin()
        remote.open(screen)
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func pause() {
        remote.close()
        turner.end()
        isTyping = false
        // During a call the display stays on for the call.
        if !call.isActive { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func close() {
        remote.close()
        isTyping = false
        turner.end()
        router.cover = nil
    }

    private func use(_ other: Int) {
        guard other != screen else { return }
        screen = other
        remote.open(other)
    }

    // MARK: Picture

    private func picture(_ layout: ScreenLayout) -> some View {
        let corners = layout.isLandscape && !layout.isFull ? 10.0 : 0
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: corners, bottomTrailingRadius: corners, style: .continuous)
        return ScreenCanvas(remote: remote, name: "Schermo \(screen + 1) del PC")
            .overlay {
                ScreenState(remote: remote, screen: screen) { use(pc.screens.first?.index ?? 0) } retry: { remote.open(screen) }
            }
            .clipShape(shape)
            .overlay {
                if layout.isLandscape {
                    if !layout.isFull { shape.strokeBorder(Theme.liveEdge, lineWidth: 1.4) }
                } else {
                    VStack {
                        Rectangle().fill(Theme.liveEdge).frame(height: 1)
                        Spacer(minLength: 0)
                        Rectangle().fill(Theme.neon).frame(height: 1.6)
                    }
                }
            }
            .allowsHitTesting(true)
            .place(layout.picture)
            .background(alignment: .topLeading) {
                FloorLight(strength: remote.phase.canBeUsed ? 0.4 : 0.12)
                    .frame(width: layout.picture.width * 1.2, height: 260)
                    .offset(x: layout.picture.minX - layout.picture.width * 0.1, y: layout.picture.maxY - 130)
            }
    }

    // MARK: Landscape

    @ViewBuilder
    private func landscape(_ layout: ScreenLayout) -> some View {
        if layout.isFull, layout.keyboard == 0 {
            IconKey(.hideKeyboard, "Mostra i comandi") { isFull = false }.opacity(0.6).place(layout.showTools)
        } else {
            place(.hide, layout) { side(.hideKeyboard, "Nascondi i comandi") { isFull = true } }
            place(.close, layout) { side(.close, "Chiudi", ink: Theme.text) { close() } }
            place(.trackpad, layout) { mode(.trackpad) }
            place(.touch, layout) { mode(.touch) }
            place(.drag, layout) { dragKey }
            place(.right, layout) { rightKey }
            place(.scroll, layout) { ScrollLane(hand: hand) }
            place(.screen, layout) {
                if pc.screens.count > 1 {
                    VStack(spacing: 0) {
                        Text("Schermo").type(.note).foregroundStyle(Theme.text2).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 2)
                        screens
                    }
                }
            }
            place(.rotate, layout) { side(.rotate, "Gira la pagina") { turner.turn(toLandscape: false) } }
        }
    }

    @ViewBuilder
    private func place(_ key: ScreenLayout.Key, _ layout: ScreenLayout, @ViewBuilder content: () -> some View) -> some View {
        if let rect = layout.key(key) { content().place(rect) }
    }

    /// A key with an icon only, as wide as the column.
    private func side(_ glyph: Glyph, _ name: String, ink: Color = Theme.light, action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon(glyph, size: 22).frame(maxWidth: .infinity) }
            .buttonStyle(KeyStyle(height: 44, ink: ink))
            .accessibilityLabel(name)
    }

    // MARK: Upright

    @ViewBuilder
    private func upright(_ layout: ScreenLayout) -> some View {
        HStack(spacing: 8) {
            IconKey(.close, "Chiudi", action: close)
            Text("Schermo \(screen + 1)").type(.subheading).foregroundStyle(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.leading, 5)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if pc.screens.count > 1 { screens.frame(width: 46 * CGFloat(min(4, pc.screens.count))) }
            IconKey(.rotate, "Gira la pagina") { turner.turn(toLandscape: true) }
        }
        .place(layout.header)

        if let rect = layout.pad {
            HStack(spacing: 10) {
                pad
                ScrollLane(hand: hand).frame(width: 52)
            }
            .place(rect)
        }
        if let rect = layout.modes {
            HStack(spacing: 8) {
                mode(.trackpad)
                mode(.touch)
                dragKey
                rightKey
            }
            .place(rect)
            .transition(.opacity)
        }
        PCKeys(hand: hand)
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .mask { fade(leading: 0, trailing: 34) }
            .place(layout.keys)
    }

    private var pad: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
        return PadGlass(hand: hand)
            .background { shape.fill(LinearGradient(colors: [Theme.panelTop, Theme.panelBottom], startPoint: .top, endPoint: .bottom)) }
            .overlay { shape.strokeBorder(Theme.edge, lineWidth: 1) }
            .overlay {
                if padUses < 3 || hand.mode == .touch {
                    ViewThatFits(in: .vertical) {
                        instructions
                        Color.clear
                    }
                    .padding(.horizontal, 24)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
                }
            }
            .clipShape(shape)
            .animation(.easeOut(duration: 0.3), value: padUses)
    }

    private var instructions: some View {
        VStack(spacing: 4) {
            Text(hand.mode == .trackpad ? "Trackpad" : "Tocco").type(.strong).foregroundStyle(Theme.text)
            Text(hand.mode == .trackpad ? "Trascina per muovere, tocca per cliccare. Con due dita scorri."
                 : "Tocca il punto sull'immagine del PC. Allarga due dita per ingrandirla.")
                .type(.secondary).foregroundStyle(Theme.text2)
        }
        .frame(maxWidth: 190)
        .multilineTextAlignment(.center)
    }

    // MARK: Keys

    private func mode(_ mode: TouchMachine.Mode) -> some View {
        let isOn = hand.mode == mode
        return Button {
            Haptics.selection()
            hand.use(mode)
        } label: {
            StackedKeyLabel(mode == .trackpad ? "Trackpad" : "Tocco", mode == .trackpad ? .trackpad : .tap, tint: nil)
        }
        .buttonStyle(.key(isOn ? .lit : .normal, height: 58))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint(mode == .trackpad ? "Il dito spinge il puntatore" : "Il puntatore va dove tocchi")
    }

    private var dragKey: some View {
        Button {
            Haptics.selection()
            hand.toggleDrag()
        } label: { StackedKeyLabel("Trascina", .drag, tint: nil) }
            .buttonStyle(.key(hand.isDragging ? .lit : .normal, height: 58))
            .accessibilityValue(hand.isDragging ? "tiene premuto" : "")
            .accessibilityHint("Prende quello che sta sotto il puntatore, poi lo lascia")
    }

    private var rightKey: some View {
        Button {
            Haptics.selection()
            hand.rightKey()
        } label: { StackedKeyLabel("Destro", .rightClick, tint: nil) }
            .buttonStyle(.key(hand.isRightNext ? .lit : .normal, height: 58))
            .accessibilityHint(hand.mode == .trackpad ? "Clic destro dove sta il puntatore" : "Il prossimo tocco è un clic destro")
    }

    private var screens: some View {
        Segments(pc.screens.prefix(4).map(\.index).sorted().map { (value: $0, title: "\($0 + 1)") }, selection: Binding(get: { screen }, set: { use($0) }))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Schermo")
    }

    // MARK: Field

    private func isRowHidden(_ layout: ScreenLayout) -> Bool { layout.isLandscape && layout.isFull && layout.keyboard == 0 }

    /// The field is always the first view of this row, so that turning the phone does not close the keyboard.
    private func row(_ layout: ScreenLayout) -> some View {
        HStack(spacing: 6) {
            PCField(hand: hand, isTyping: $isTyping)
                .frame(maxWidth: layout.isLandscape ? min(206, layout.row.width * 0.36) : .infinity)
            if layout.isLandscape {
                PCKeys(hand: hand).mask { fade(leading: 0, trailing: 30) }
            }
            if layout.keyboard > 0 {
                PCKey(width: 50) { isTyping = false } label: { Icon(.keyboard, size: 22) }
                    .accessibilityLabel("Chiudi la tastiera")
            } else {
                PCKey(width: 50, goesOn: true) { hand.backspace() } label: { Icon(.backspace, size: 22) }
                    .accessibilityLabel("Cancella")
                PCKey(width: 56) { hand.press("enter") } label: { Icon(.returnKey, size: 22) }
                    .accessibilityLabel("Invio")
            }
        }
    }

    private func fade(leading: CGFloat, trailing: CGFloat) -> some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: leading)
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: trailing)
        }
        // The glow of a lit key goes a little over and under the row.
        .padding(.vertical, -14)
    }

    // MARK: Automatic pictures

    private func showStep() {
        guard let step = LaunchOptions.step else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            switch step {
            case "landscape": turner.turn(toLandscape: true)
            case "mirrored": turner.turnMirrored()
            case "full":
                turner.turn(toLandscape: true)
                isFull = true
            case "typing": isTyping = true
            case "typing-landscape":
                turner.turn(toLandscape: true)
                try? await Task.sleep(for: .seconds(1.5))
                isTyping = true
            case "touch": hand.use(.touch)
            case "ctrl": hand.tap(.ctrl)
            default: break
            }
        }
    }
}

private extension View {
    /// At this place of a stack that begins at the top left corner.
    func place(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
    }
}
