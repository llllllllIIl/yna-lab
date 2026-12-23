import SwiftUI

/// A monitor drawn with one line of light: from the left end of the foot, up the neck, around the screen and down to the right end.
struct MonitorLine: Shape {
    /// How much of it is there, from the foot both ways.
    var progress: CGFloat = 1
    /// From the bottom of the screen to the foot.
    static let foot: CGFloat = 17

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let whole = Self.line(in: rect)
        guard progress < 1 else { return whole }
        var path = Path()
        guard progress > 0 else { return path }
        path.addPath(whole.trimmedPath(from: 0, to: progress / 2))
        path.addPath(whole.trimmedPath(from: 1 - progress / 2, to: 1))
        return path
    }

    private static func line(in rect: CGRect) -> Path {
        let gap: CGFloat = 13, half: CGFloat = 62, bend: CGFloat = 7, corner: CGFloat = 15
        let middle = rect.midX, bottom = rect.maxY, screen = rect.maxY - foot
        return Path { path in
            path.move(to: CGPoint(x: middle - half, y: bottom))
            path.addArc(tangent1End: CGPoint(x: middle - gap, y: bottom), tangent2End: CGPoint(x: middle - gap, y: screen), radius: bend)
            path.addArc(tangent1End: CGPoint(x: middle - gap, y: screen), tangent2End: CGPoint(x: rect.minX, y: screen), radius: bend)
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: screen), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: corner)
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: corner)
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: screen), radius: corner)
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: screen), tangent2End: CGPoint(x: middle + gap, y: screen), radius: corner)
            path.addArc(tangent1End: CGPoint(x: middle + gap, y: screen), tangent2End: CGPoint(x: middle + gap, y: bottom), radius: bend)
            path.addArc(tangent1End: CGPoint(x: middle + gap, y: bottom), tangent2End: CGPoint(x: middle + half, y: bottom), radius: bend)
            path.addLine(to: CGPoint(x: middle + half, y: bottom))
        }
    }
}

/// The PC with its real picture inside: touch it to call Claude. When the PC is away it says why and gives the way out.
struct CallHero: View {
    @Environment(Connection.self) private var connection
    @Environment(CallCenter.self) private var call
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var light = 0.0
    @State private var progress: CGFloat = 1
    @State private var lighting: Task<Void, Never>?

    /// Two changes of light are nice once, not at every short absence.
    private static var lastShow = Date.distantPast

    private struct Look {
        let title, text: String
        let glyph: Glyph
        var isLit = false
        let action: () -> Void
    }

    var body: some View {
        let look = look
        Button(action: look.action) {
            ZStack(alignment: .bottom) {
                picture
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(look.title).type(.heading).foregroundStyle(Theme.text).lineLimit(2).minimumScaleFactor(0.75)
                        Text(look.text).type(.secondary).foregroundStyle(Theme.textOnLight).lineLimit(2).minimumScaleFactor(0.85)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    HeroPlate(glyph: look.glyph, isLit: look.isLit)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }
            .aspectRatio(353 / 176, contentMode: .fit)
            .padding(.bottom, MonitorLine.foot)
            .overlay {
                ZStack {
                    if light < 1 || progress < 1 { Tube(shape: MonitorLine(), light: 0) }
                    if light > 0 { Tube(shape: MonitorLine(progress: progress), light: light) }
                }
            }
            .background { FloorLight(strength: 0.5 * light).padding(.horizontal, -60).padding(.vertical, -70) }
            .contentShape(Rectangle())
        }
        .buttonStyle(HeroPress())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(look.title)
        .accessibilityHint(look.text)
        .accessibilityIdentifier("call-pc")
        .onChange(of: connection.isOnline, initial: true) { _, isOnline in isOnline ? turnOn() : turnOff() }
    }

    private var picture: some View {
        GeometryReader { space in
            PCPicture(screen: 0, hasPlaceholder: false)
                .frame(width: space.size.width, height: space.size.width * 9 / 16)
                .frame(height: space.size.height, alignment: .top)
                .overlay {
                    LinearGradient(stops: [
                        .init(color: Color(hex: 0x030A20, opacity: 0.10), location: 0),
                        .init(color: Color(hex: 0x030A20, opacity: 0.32), location: 0.34),
                        .init(color: Color(hex: 0x030A20, opacity: 0.93), location: 0.74),
                    ], startPoint: .top, endPoint: .bottom)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .accessibilityHidden(true)
    }

    private var look: Look {
        let name = connection.pcName ?? "Il PC"
        if call.isActive { return Look(title: "Torna alla chiamata", text: "Claude è in linea", glyph: .phone, isLit: true) { call.isExpanded = true } }
        switch connection.state {
        case .online: return Look(title: "Chiama Claude sul PC", text: "Vede lo schermo e lo usa per te", glyph: .phone, isLit: true) { call.start(.pc) }
        case .searching: return Look(title: "Cerco il PC…", text: "Un momento", glyph: .refresh) { connection.kick() }
        case .reconnecting: return Look(title: "Ricollego il PC…", text: "Un momento", glyph: .refresh) { connection.kick() }
        case .unpaired: return Look(title: "Collega il tuo PC", text: "Basta inquadrare un codice", glyph: .link, isLit: true) { router.open(.pairing) }
        case .needsRepair:
            return Look(title: "Il PC non riconosce il telefono", text: "Tocca per collegarlo di nuovo", glyph: .link) { router.open(.pairing) }
        case .outdatedPC:
            return Look(title: "Il programma sul PC è vecchio", text: "Aggiornalo, poi tocca per riprovare", glyph: .refresh) { connection.kick() }
        case .offline where connection.localNetworkDenied:
            return Look(title: "Non posso usare la rete di casa", text: "Attiva «Rete locale» nelle Impostazioni", glyph: .settings) { PhoneSettings.open() }
        case .offline:
            let seen = connection.lastSeen.map { "Visto l'ultima volta \(Self.moment($0))" } ?? "Controlla che sia acceso e collegato"
            return Look(title: "\(name) non risponde", text: seen, glyph: .refresh) { connection.kick() }
        }
    }

    static func moment(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDate(date, inSameDayAs: Now.date) ? "alle \(time)" : "il \(date.formatted(.dateTime.day().month(.wide))) alle \(time)"
    }

    /// Off, 60%, 15%, on: the way a tube starts. The line grows from the foot.
    private func turnOn() {
        lighting?.cancel()
        guard !reduceMotion, Date().timeIntervalSince(Self.lastShow) > 600 else {
            progress = 1
            withAnimation(.easeOut(duration: 0.2)) { light = 1 }
            return
        }
        Self.lastShow = Date()
        lighting = Task {
            progress = 0.02
            light = 0.6
            withAnimation(.easeOut(duration: 0.45)) { progress = 1 }
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            light = 0.15
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { light = 1 }
        }
    }

    private func turnOff() {
        lighting?.cancel()
        progress = 1
        withAnimation(.easeOut(duration: 0.3)) { light = 0 }
    }
}

/// The key drawn inside the hero: the whole hero is touched, not only this.
private struct HeroPlate: View {
    let glyph: Glyph
    let isLit: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Icon(glyph, size: 28)
            .foregroundStyle(isLit ? Theme.ink : Theme.light)
            .frame(width: 56, height: 56)
            .background { shape.fill(LinearGradient(colors: isLit ? [Color(hex: 0x43BEFF), Color(hex: 0x1488FF)] : [Theme.keyTop, Theme.keyBottom], startPoint: .top, endPoint: .bottom)) }
            .overlay { shape.strokeBorder(isLit ? Color(hex: 0xA6E1FF) : Theme.keyEdge, lineWidth: 1) }
            .shadow(color: isLit ? Color(hex: 0x1278FF, opacity: 0.6) : .clear, radius: 10)
    }
}

struct HeroPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? 0.06 : 0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

/// The call where Claude sees the iPhone and guides. Claude itself runs on the PC, so that must be there.
struct PhoneCallKey: View {
    @Environment(Connection.self) private var connection
    @Environment(CallCenter.self) private var call

    var body: some View {
        let isReady = connection.isOnline && !call.isActive
        Button { call.start(.phone) } label: {
            HStack(spacing: 18) {
                LightCanvas { context, size in
                    let shape = Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 1.2, dy: 1.2), cornerRadius: 7, style: .continuous)
                    let speaker = Path { path in
                        path.move(to: CGPoint(x: size.width / 2 - 3.5, y: 6.5))
                        path.addLine(to: CGPoint(x: size.width / 2 + 3.5, y: 6.5))
                    }
                    if isReady {
                        context.index(shape, strength: 0.9)
                        context.stroke(speaker, with: .color(Theme.core), style: .neon(1.8))
                    } else {
                        context.glass(shape, width: 3)
                    }
                }
                .frame(width: 27, height: 48)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Chiama dal telefono").type(.question).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.8)
                    Text(connection.isOnline ? "Vede l'iPhone e ti guida" : "Serve il PC acceso").type(.secondary).foregroundStyle(Theme.text2)
                }
                Spacer(minLength: 0)
                Icon(.phone, size: 24).foregroundStyle(isReady ? Theme.light : Theme.text3)
                    .frame(width: 48, height: 48)
                    .background { RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous).fill(LinearGradient(colors: [Theme.keyTop, Theme.keyBottom], startPoint: .top, endPoint: .bottom)) }
                    .overlay { RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous).strokeBorder(isReady ? Theme.keyEdge : Color(hex: 0x1A3365), lineWidth: 1) }
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .padding(.vertical, 9)
            .panel()
            .contentShape(Rectangle())
        }
        .buttonStyle(HeroPress())
        .disabled(!isReady)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("call-phone")
    }
}
