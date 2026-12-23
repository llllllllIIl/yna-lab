import SwiftUI

/// The alarm ringing like a call from Claude, when the app is open. On the lock screen iOS draws its own.
struct RingingView: View {
    @Environment(AlarmService.self) private var alarms
    @Environment(AgendaStore.self) private var agenda

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { _ in page(now: Now.date) }
            .background { FirstLight().ignoresSafeArea() }
            .statusBarHidden(false)
    }

    private func page(now: Date) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12).frame(maxHeight: 40)
            Text(AgendaWords.day(now, now: now)).type(.body).fontWeight(.semibold).foregroundStyle(Theme.textOnLight)
            TubeText(text: AgendaWords.time(now), height: 104, width: 8).padding(.top, 24)
            Text(greeting(now)).type(.title).foregroundStyle(Theme.text).padding(.top, 36)
            Text(alarms.isCall ? "Claude ti chiama" : name).type(.body).foregroundStyle(Theme.textOnLight)
            Spacer(minLength: 8)
            FaceRing(radius: 62, mood: .connecting)
            Spacer(minLength: 8)
            day(now)
            Spacer(minLength: 16)
            VStack(spacing: 14) {
                SlideToAnswer(title: alarms.isCall ? "Scorri per rispondere" : "Scorri per iniziare", glyph: alarms.isCall ? .phone : .sunrise, action: alarms.answer)
                HStack(spacing: 10) {
                    Button(action: alarms.snooze) { KeyLabel("Richiama tra \(alarms.ringing?.snoozeMinutes ?? alarms.snoozeMinutes) minuti") }.buttonStyle(.key(.normal, height: 58))
                    Button(action: alarms.stop) { KeyLabel("Ferma") }.buttonStyle(.key(.normal, height: 58)).frame(width: 104)
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var name: String {
        let label = alarms.alarm(alarms.ringing?.alarm)?.label ?? ""
        return label.isEmpty ? "È ora" : label
    }

    private func greeting(_ now: Date) -> String {
        let hour = Calendar.current.component(.hour, from: now)
        return hour < 4 ? "Buonanotte" : hour < 13 ? "Buongiorno" : hour < 18 ? "Buon pomeriggio" : "Buonasera"
    }

    /// "Oggi hai 4 impegni. Il primo alle 09:00, riunione con lo studio".
    private func day(_ now: Date) -> some View {
        let events = agenda.events(on: now).filter { !$0.done && ($0.isAllDay || $0.end > now) }
        let first = events.first { !$0.isAllDay && $0.start > now }
        return VStack(spacing: 4) {
            Text(events.isEmpty ? "Oggi non hai impegni" : "Oggi hai \(AgendaWords.count(events.count))").type(.strong).foregroundStyle(Theme.text)
            if let first { Text("Il primo \(AgendaWords.at(first.start)), \(first.title)").type(.secondary).foregroundStyle(Theme.textOnLight).lineLimit(1) }
        }
        .padding(.horizontal, Theme.margin)
        .accessibilityElement(children: .combine)
    }
}

/// The first light behind the horizon.
private struct FirstLight: View {
    var body: some View {
        ZStack {
            LinearGradient(stops: [.init(color: Color(hex: 0x020714), location: 0), .init(color: Color(hex: 0x051B52), location: 0.4), .init(color: Color(hex: 0x0B4BC2), location: 0.74)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [.init(color: Theme.night.opacity(0), location: 0.58), .init(color: Theme.night, location: 0.86)], startPoint: .top, endPoint: .bottom)
        }
    }
}

/// The key goes from one end of the track to the other. With VoiceOver it is one button.
struct SlideToAnswer: View {
    let title: String
    let glyph: Glyph
    let action: () -> Void
    @State private var offset: CGFloat = 0
    @State private var isDone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let height: CGFloat = 76, key: CGFloat = 64, gap: CGFloat = 6

    var body: some View {
        GeometryReader { space in
            let way = space.size.width - Self.key - Self.gap * 2
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous)
            ZStack(alignment: .leading) {
                shape.fill(Theme.deep.opacity(0.92)).overlay { shape.strokeBorder(Theme.liveEdge, lineWidth: 1.2) }
                shape.fill(Theme.chosen).frame(width: offset + Self.key + Self.gap * 2).opacity(offset > 0 ? 0.8 : 0)
                HStack(spacing: 14) {
                    Text(title).type(.question).foregroundStyle(Theme.text)
                    Chevrons(isMoving: !reduceMotion)
                }
                .frame(maxWidth: .infinity)
                .padding(.leading, Self.key)
                .opacity(1 - Double(offset / max(1, way)) * 1.6)
                RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x4CC0FF), Color(hex: 0x1478FF)], startPoint: .top, endPoint: .bottom))
                    .overlay { RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous).strokeBorder(Color(hex: 0xA6E1FF), lineWidth: 1) }
                    .overlay { Icon(glyph, size: 30).foregroundStyle(Theme.ink) }
                    .frame(width: Self.key, height: Self.key)
                    .glow(radius: 12)
                    .offset(x: Self.gap + offset)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        guard !isDone else { return }
                        offset = min(way, max(0, value.translation.width))
                    }.onEnded { value in finish(way, value.predictedEndTranslation.width) })
            }
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.replacing("Scorri per ", with: "").firstUppercased)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, action)
        .accessibilityIdentifier("slide-to-answer")
    }

    private func finish(_ way: CGFloat, _ predicted: CGFloat) {
        guard !isDone else { return }
        // Most of the way, or a decided throw.
        guard offset > way * 0.75 || (offset > way * 0.35 && predicted > way) else {
            return withAnimation(Theme.Motion.panel) { offset = 0 }
        }
        isDone = true
        Haptics.success()
        withAnimation(.easeOut(duration: 0.16)) { offset = way } completion: { action() }
    }
}

/// Three arrows that light one after the other.
private struct Chevrons: View {
    let isMoving: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !isMoving)) { time in
            let phase = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.5) / 1.5 * 4
            HStack(spacing: -10) {
                ForEach(0..<3, id: \.self) { index in
                    Icon(.next, size: 20).foregroundStyle(Theme.light).opacity(isMoving ? 0.3 + 0.7 * Falloff.gauss(phase - Double(index) - 0.5, 0.7) : 0.7)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
