import SwiftUI

/// The monitors as objects in a dark room: the one in front inside a tube of light, the other leaning behind it.
struct MonitorsView: View {
    @Binding var front: Int
    /// Of the whole block; a second monitor runs over its right edge.
    let width: CGFloat
    /// What a touch on the front one does; nil when there is nothing to open.
    var open: ((Int) -> Void)?
    @Environment(PCModel.self) private var pc
    @Environment(Connection.self) private var connection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let all = pc.screens.map(\.index)
        let front = all.contains(front) || all.isEmpty ? front : all[0]
        let behind = all.isEmpty ? nil : all.count > 1 ? all[((all.firstIndex(of: front) ?? 0) + 1) % all.count] : nil
        let main = CGSize(width: behind == nil ? width : (width * 0.9125).rounded(), height: ((behind == nil ? width : width * 0.9125) / 1.75).rounded())
        let shown = [front] + (behind.map { [$0] } ?? [])

        ZStack(alignment: .topLeading) {
            FloorLight(strength: connection.isOnline ? 0.5 : 0.1)
                .frame(width: main.width * 1.4, height: main.height * 1.9)
                .position(x: main.width / 2, y: main.height * 0.78)
            ForEach(shown.sorted(), id: \.self) { screen in
                let isFront = screen == front
                Monitor(screen: screen, isFront: isFront, size: isFront ? main : CGSize(width: main.width * 0.67, height: main.width * 0.67 / 1.77))
                    .rotation3DEffect(.degrees(isFront || reduceMotion ? 0 : -34), axis: (x: 0, y: 1, z: 0), perspective: 0.7)
                    .position(x: isFront ? main.width / 2 : main.width + (reduceMotion ? -28 : 0), y: main.height / 2)
                    .zIndex(isFront ? 1 : 0)
                    .onTapGesture {
                        if isFront {
                            open?(screen)
                        } else {
                            Haptics.selection()
                            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : Theme.Motion.panel) { self.front = screen }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Schermo \(screen + 1) del PC")
                    .accessibilityHint(isFront ? (open == nil ? "" : "Apre lo schermo per usarlo") : "Lo porta davanti")
                    .accessibilityAddTraits(isFront && open == nil ? .isImage : .isButton)
            }
        }
        .frame(width: width, height: main.height, alignment: .topLeading)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : Theme.Motion.panel, value: front)
    }
}

private struct Monitor: View {
    let screen: Int
    let isFront: Bool
    let size: CGSize
    @Environment(Connection.self) private var connection

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isFront ? 14 : 9, style: .continuous)
        // The frame is a little higher than 16:9: the picture fills it.
        PCPicture(screen: screen, isLive: isFront)
            .frame(width: max(size.width, size.height * 16 / 9) + 1)
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .colorMultiply(Color(white: isFront ? 1 : 0.72))
            .overlay {
                if isFront, !connection.isOnline, connection.state != .reconnecting { LastSeen() }
            }
            .overlay { if !isFront { shape.strokeBorder(Theme.keyEdge.opacity(connection.isOnline ? 1 : 0.5), lineWidth: 1) } }
            .overlay { if isFront { MonitorTube(isOn: connection.isOnline || connection.state == .reconnecting).transition(.opacity) } }
            .shadow(color: .black.opacity(isFront ? 0.45 : 0), radius: 14, x: 8)
            .contentShape(shape)
    }
}

/// On the glass of a PC that does not answer.
private struct LastSeen: View {
    @Environment(Connection.self) private var connection

    var body: some View {
        VStack(spacing: 12) {
            Icon(.power, size: 26).foregroundStyle(Theme.text2)
            if let seen = connection.lastSeen {
                Text("Visto l'ultima volta \(Self.when(seen))").type(.strong).foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
    }

    static func when(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return "alle \(time)" }
        if Calendar.current.isDateInYesterday(date) { return "ieri alle \(time)" }
        return "il \(date.formatted(.dateTime.day().month(.wide))) alle \(time)"
    }
}

/// The tube around the front monitor. When the PC comes back it flickers twice, then the light climbs from the foot on
/// both sides; not more than once every ten minutes.
private struct MonitorTube: View {
    let isOn: Bool
    @State private var light = 0.0
    @State private var drawn = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static var litAt = Date.distantPast

    var body: some View {
        Tube(shape: ScreenOutline(radius: 14, drawn: drawn), width: 3.4, light: light)
            .onAppear {
                light = isOn ? 1 : 0
                if isOn { Self.litAt = Date() }
            }
            .task(id: isOn) { await change() }
    }

    private func change() async {
        guard (light > 0.5) != isOn else { return }
        guard isOn, !reduceMotion, Date().timeIntervalSince(Self.litAt) > 600 else {
            withAnimation(.easeInOut(duration: 0.2)) { light = isOn ? 1 : 0 }
            return
        }
        Self.litAt = Date()
        light = 0.6
        try? await Task.sleep(for: .milliseconds(60))
        light = 0.15
        try? await Task.sleep(for: .milliseconds(90))
        drawn = 0.02
        light = 1
        withAnimation(.easeOut(duration: 0.45)) { drawn = 1 }
    }
}

/// A rounded rectangle that begins at the middle of its foot and closes at the top.
private struct ScreenOutline: Shape {
    let radius: CGFloat
    /// 0…1
    var drawn: Double

    var animatableData: Double {
        get { drawn }
        set { drawn = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height / 2)
        guard drawn < 0.999 else { return Path(roundedRect: rect, cornerRadius: r, style: .continuous) }
        return Path { path in
            for side in [CGFloat(-1), 1] {
                func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.midX + side * x, y: y) }
                let half = rect.width / 2
                let whole = Path { path in
                    path.move(to: place(0, rect.maxY))
                    path.addLine(to: place(half - r, rect.maxY))
                    path.addQuadCurve(to: place(half, rect.maxY - r), control: place(half, rect.maxY))
                    path.addLine(to: place(half, rect.minY + r))
                    path.addQuadCurve(to: place(half - r, rect.minY), control: place(half, rect.minY))
                    path.addLine(to: place(0, rect.minY))
                }
                path.addPath(whole.trimmedPath(from: 0, to: drawn))
            }
        }
    }
}
