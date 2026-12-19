import SwiftUI

/// Full-screen remote view of a PC screen: tap = click, double tap = double click, long press = right click,
/// drag = mouse drag ("Clic" mode) or move the zoomed picture ("Sposta" mode), pinch = zoom,
/// side strip = mouse wheel, keyboard field + keys.
struct ScreenViewer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var socket = ScreenSocket()
    @State private var screens: [ScreenInfo] = []
    @State private var screen = 0
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var panStart: CGSize = .zero
    @State private var moveMode = false
    @State private var dragging = false
    @State private var typed = ""
    @State private var showKeyboard = false
    @State private var scrollAccumulator: CGFloat = 0
    @FocusState private var keyboardFocused: Bool

    var body: some View {
        VStack(spacing: 10) {
            topBar
            GeometryReader { geo in
                ZStack {
                    Color.black
                    if let image = socket.image {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .scaleEffect(zoom)
                            .offset(pan)
                    } else {
                        ProgressView().tint(Theme.primary)
                    }
                    if let error = socket.error {
                        Text(error).font(.footnote.weight(.semibold)).padding(10)
                            .background(Capsule().fill(Theme.danger.opacity(0.85)))
                            .frame(maxHeight: .infinity, alignment: .top).padding(.top, 8)
                    }
                }
                .contentShape(Rectangle())
                .gesture(tapGestures(size: geo.size))
                .simultaneousGesture(dragGesture(size: geo.size))
                .simultaneousGesture(MagnifyGesture().onChanged { v in zoom = min(4, max(1, v.magnification)) }
                    .onEnded { _ in if zoom < 1.05 { withAnimation(Theme.spring) { zoom = 1; pan = .zero } } })
                .overlay(alignment: .trailing) { scrollStrip(size: geo.size) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            keyboardBar
        }
        .padding(10)
        .background(Theme.background.ignoresSafeArea())
        .task {
            screens = (try? await model.client.screens()) ?? []
            socket.connect(client: model.client, screen: screen)
        }
        .onDisappear { socket.disconnect() }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.headline).padding(10).background(Circle().fill(.white.opacity(0.08)))
            }
            .buttonStyle(.pressable)
            Picker("Schermo", selection: $screen) {
                ForEach(screens.isEmpty ? [0] : screens.map(\.index), id: \.self) { i in
                    Text("Schermo \(i + 1)").tag(i)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: screen) { _, s in
                zoom = 1; pan = .zero
                socket.connect(client: model.client, screen: s)
            }
            Button { moveMode.toggle(); Theme.tap() } label: {
                Image(systemName: moveMode ? "hand.draw.fill" : "cursorarrow.click")
                    .font(.headline).padding(10)
                    .background(Circle().fill(moveMode ? Theme.accent.opacity(0.35) : .white.opacity(0.08)))
            }
            .buttonStyle(.pressable)
        }
    }

    private func point(_ location: CGPoint, _ size: CGSize) -> CGPoint? {
        guard let image = socket.image else { return nil }
        return TouchMapper.normalized(point: location, container: size, imageSize: image.size, zoom: zoom, pan: pan)
    }

    private func tapGestures(size: CGSize) -> some Gesture {
        let double = SpatialTapGesture(count: 2).onEnded { v in
            if let p = point(v.location, size) { Theme.tap(); socket.doubleTap(p) }
        }
        let single = SpatialTapGesture(count: 1).onEnded { v in
            if let p = point(v.location, size) { Theme.tap(); socket.tap(p) }
        }
        return double.exclusively(before: single)
    }

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                if moveMode {
                    pan = CGSize(width: panStart.width + v.translation.width, height: panStart.height + v.translation.height)
                    return
                }
                guard let p = point(v.location, size) else { return }
                if !dragging, let start = point(v.startLocation, size) {
                    dragging = true
                    socket.down(start)
                }
                socket.move(p)
            }
            .onEnded { v in
                if moveMode { panStart = pan; return }
                if dragging, let p = point(v.location, size) ?? point(v.startLocation, size) { socket.up(p) }
                dragging = false
            }
    }

    /// Right edge: drag up/down to turn the mouse wheel; long press anywhere on it = right click in the centre.
    private func scrollStrip(size: CGSize) -> some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(.white.opacity(0.08))
            .frame(width: 26)
            .overlay(Image(systemName: "arrow.up.arrow.down").font(.caption2).foregroundStyle(Theme.secondaryText))
            .padding(.vertical, 40)
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { v in
                    let delta = v.translation.height - scrollAccumulator
                    if abs(delta) > 24 {
                        socket.scroll(CGPoint(x: 0.5, y: 0.5), notches: delta > 0 ? 1 : -1)
                        scrollAccumulator = v.translation.height
                    }
                }
                .onEnded { _ in scrollAccumulator = 0 })
            .onLongPressGesture { socket.rightClick(CGPoint(x: 0.5, y: 0.5)) }
            .padding(.trailing, 4)
    }

    private var keyboardBar: some View {
        HStack(spacing: 8) {
            TextField("Scrivi sul PC…", text: $typed)
                .focused($keyboardFocused)
                .submitLabel(.send)
                .onSubmit {
                    if !typed.isEmpty { socket.type(typed) }
                    socket.key("enter")
                    typed = ""
                    keyboardFocused = true
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.07)))
            ForEach([("delete.left", "backspace"), ("escape", "escape"), ("arrow.right.to.line", "tab")], id: \.1) { icon, key in
                Button { socket.key(key) } label: {
                    Image(systemName: icon).frame(width: 36, height: 36).background(Circle().fill(.white.opacity(0.08)))
                }
                .buttonStyle(.pressable)
            }
        }
    }
}
