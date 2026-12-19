import SwiftUI

/// Remote desktop view of a PC screen, like an RDP app.
/// Trackpad mode (default): drag moves the cursor, tap = click, double tap = double click,
/// long press = right click, "Trascina" holds the left button. Tap mode: touch exactly where to click.
struct ScreenViewer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var socket = ScreenSocket()
    @State private var screens: [ScreenInfo] = []
    @State private var screen = 0
    @State private var trackpad = true
    @State private var rotated = false
    @State private var holding = false
    @State private var lastTranslation: CGSize = .zero
    @State private var dragging = false
    @State private var typed = ""
    @State private var scrollAccumulator: CGFloat = 0
    @FocusState private var keyboardFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            topBar
            GeometryReader { geo in
                ZStack {
                    Color.black
                    if let image = socket.image {
                        let shown = displayedSize(image.size, in: geo.size)
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: shown.width, height: shown.height)
                            .rotationEffect(.degrees(rotated ? 90 : 0))
                    } else {
                        ProgressView().tint(Theme.neon)
                    }
                    if let error = socket.error {
                        Text(error).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Theme.danger.opacity(0.9)))
                            .frame(maxHeight: .infinity, alignment: .top).padding(.top, 8)
                    }
                }
                .clipped()
                .contentShape(Rectangle())
                .gesture(trackpad ? AnyGesture(trackpadGesture(geo.size).map { _ in () }) : AnyGesture(tapGesture(geo.size).map { _ in () }))
                .simultaneousGesture(dragGesture(geo.size))
                .overlay(alignment: .trailing) { scrollStrip }
            }
            bottomBar
        }
        .background(Color.black.ignoresSafeArea())
        .task {
            screens = (try? await model.client.screens()) ?? []
            socket.connect(client: model.client, screen: screen, fps: 15, maxWidth: 1600)
        }
        .onDisappear {
            if holding { socket.release() }
            socket.disconnect()
        }
        .statusBarHidden()
    }

    // MARK: Bars

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: { Image(systemName: "xmark").font(.headline) }
            if screens.count > 1 {
                Picker("Schermo", selection: $screen) {
                    ForEach(screens) { Text("Schermo \($0.index + 1)").tag($0.index) }
                }
                .pickerStyle(.segmented)
                .onChange(of: screen) { _, s in socket.connect(client: model.client, screen: s, fps: 15, maxWidth: 1600) }
            } else {
                Spacer()
            }
            Button { rotated.toggle(); Theme.tap() } label: { Image(systemName: "rotate.right").font(.headline) }
        }
        .foregroundStyle(Theme.neon)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.background)
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                modeButton("Trackpad", icon: "rectangle.and.hand.point.up.left", on: trackpad) { trackpad = true }
                modeButton("Tocco", icon: "hand.tap", on: !trackpad) { trackpad = false }
                modeButton("Trascina", icon: "hand.draw", on: holding) {
                    holding.toggle()
                    holding ? socket.press() : socket.release()
                }
                modeButton("Destro", icon: "cursorarrow.click.2", on: false) { socket.click(right: true) }
            }
            HStack(spacing: 8) {
                TextField("Scrivi o detta sul PC…", text: $typed)
                    .focused($keyboardFocused)
                    .submitLabel(.send)
                    .onSubmit {
                        if !typed.isEmpty { socket.type(typed) }
                        socket.key("enter")
                        typed = ""
                        keyboardFocused = true
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.cell))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
                ForEach([("delete.left", "backspace"), ("escape", "escape"), ("arrow.right.to.line", "tab")], id: \.1) { icon, key in
                    Button { socket.key(key) } label: {
                        Image(systemName: icon).foregroundStyle(Theme.text).frame(width: 38, height: 38)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.cell))
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
        .padding(10)
        .background(Theme.background)
    }

    private func modeButton(_ title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Theme.tap(); action() } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 17))
                Text(title).font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(on ? Theme.background : Theme.text)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Theme.neon : Theme.cell))
            .shadow(color: on ? Theme.neon.opacity(0.6) : .clear, radius: 8)
        }
        .buttonStyle(.plain)
    }

    // MARK: Geometry

    /// Size of the picture as drawn (before rotation), fitted to the container.
    private func displayedSize(_ image: CGSize, in container: CGSize) -> CGSize {
        let box = rotated ? CGSize(width: container.height, height: container.width) : container
        let scale = min(box.width / max(1, image.width), box.height / max(1, image.height))
        return CGSize(width: image.width * scale, height: image.height * scale)
    }

    private func pixelsPerPoint(_ container: CGSize) -> CGFloat {
        guard let image = socket.image else { return 1 }
        let shown = displayedSize(image.size, in: container)
        let pcWidth = socket.screenSize.width > 0 ? socket.screenSize.width : image.size.width
        return pcWidth / max(1, shown.width)
    }

    /// Absolute position for Tap mode (0…1 on the PC screen), undoing the rotation.
    private func point(_ location: CGPoint, _ size: CGSize) -> CGPoint? {
        guard let image = socket.image else { return nil }
        let shown = displayedSize(image.size, in: size)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        var v = CGPoint(x: location.x - center.x, y: location.y - center.y)
        if rotated { v = CGPoint(x: v.y, y: -v.x) }
        let x = v.x / shown.width + 0.5, y = v.y / shown.height + 0.5
        guard (0...1).contains(x), (0...1).contains(y) else { return nil }
        return CGPoint(x: x, y: y)
    }

    // MARK: Gestures

    private func trackpadGesture(_ size: CGSize) -> some Gesture {
        let double = TapGesture(count: 2).onEnded { Theme.tap(); socket.click(count: 2) }
        let single = TapGesture(count: 1).onEnded { Theme.tap(); socket.click() }
        let long = LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            socket.click(right: true)
        }
        return long.exclusively(before: double.exclusively(before: single))
    }

    private func tapGesture(_ size: CGSize) -> some Gesture {
        let double = SpatialTapGesture(count: 2).onEnded { v in if let p = point(v.location, size) { Theme.tap(); socket.doubleTap(p) } }
        let single = SpatialTapGesture(count: 1).onEnded { v in if let p = point(v.location, size) { Theme.tap(); socket.tap(p) } }
        return double.exclusively(before: single)
    }

    private func dragGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                if trackpad {
                    let d = CGSize(width: v.translation.width - lastTranslation.width, height: v.translation.height - lastTranslation.height)
                    lastTranslation = v.translation
                    let move = TrackpadMath.cursorDelta(fingerDelta: d, pixelsPerPoint: pixelsPerPoint(size), rotated: rotated)
                    if move.dx != 0 || move.dy != 0 { socket.moveCursor(dx: move.dx, dy: move.dy) }
                } else {
                    guard let p = point(v.location, size) else { return }
                    if !dragging, let start = point(v.startLocation, size) { dragging = true; socket.down(start) }
                    socket.move(p)
                }
            }
            .onEnded { v in
                lastTranslation = .zero
                if !trackpad, dragging, let p = point(v.location, size) ?? point(v.startLocation, size) { socket.up(p) }
                dragging = false
            }
    }

    /// Right edge: drag up/down to turn the mouse wheel where the cursor is.
    private var scrollStrip: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Theme.neon.opacity(0.12))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
            .frame(width: 24)
            .overlay(Image(systemName: "arrow.up.arrow.down").font(.caption2).foregroundStyle(Theme.neon))
            .padding(.vertical, 60)
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { v in
                    let delta = v.translation.height - scrollAccumulator
                    if abs(delta) > 22 {
                        socket.wheel(delta > 0 ? 1 : -1)
                        scrollAccumulator = v.translation.height
                    }
                }
                .onEnded { _ in scrollAccumulator = 0 })
            .padding(.trailing, 4)
    }
}
