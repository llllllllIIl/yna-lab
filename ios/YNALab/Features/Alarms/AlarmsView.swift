import SwiftUI

/// The night until the next alarm, the alarms, and how they ring.
struct AlarmsView: View {
    @Environment(AlarmService.self) private var alarms
    @Environment(Banners.self) private var banners
    @Environment(Router.self) private var router
    @State private var sheet: AlarmSheet?
    @State private var top = ScrollPosition()

    var body: some View {
        VStack(spacing: 0) {
            SectionHeader("Sveglie") { IconKey(.plus, "Nuova sveglia") { new() } }
            ScrollView {
                VStack(spacing: 0) {
                    if alarms.isRefused { AlarmPermissionCard().padding(.horizontal, Theme.margin).padding(.bottom, 14) }
                    TimelineView(.everyMinute) { _ in NightArc(next: alarms.next(after: Now.date), now: Now.date, isEmpty: alarms.alarms.isEmpty) }
                    list
                    AlarmChoices().padding(.horizontal, Theme.margin).padding(.top, 18)
                    Text(alarms.isCall ? "Se il PC è acceso ti chiama Claude, altrimenti l'iPhone suona e legge l'agenda." : "Suona come una sveglia normale, anche in silenzioso.")
                        .type(.note).foregroundStyle(Theme.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Theme.margin + 4)
                        .padding(.top, 12)
                        .padding(.bottom, 24)
                }
            }
            .scrollPosition($top)
        }
        .page()
        .sheet(item: $sheet) { AlarmEditor(alarm: $0.alarm, isNew: $0.isNew) }
        .onChange(of: router.request, initial: true) { if router.take(.newAlarm) { new() } }
        .onChange(of: router.topRequests) { if router.tab == .alarms { withAnimation(Theme.Motion.panel) { top.scrollTo(edge: .top) } } }
        .onAppear { if LaunchOptions.step == "edit", let alarm = alarms.alarms.first { sheet = AlarmSheet(alarm: alarm, isNew: false) } }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(alarms.alarms) { alarm in
                SwipeToDelete(name: "Elimina la sveglia delle \(AlarmWords.time(hour: alarm.hour, minute: alarm.minute))") { delete(alarm) } content: {
                    AlarmRow(alarm: alarm, isRefused: alarms.isRefused) { sheet = AlarmSheet(alarm: alarm, isNew: false) }
                }
                .transition(.opacity.combined(with: .move(edge: .leading)))
                if alarm.id != alarms.alarms.last?.id { Hairline().padding(.leading, Theme.margin) }
            }
        }
        .animation(Theme.Motion.list, value: alarms.alarms.map(\.id))
    }

    private func new() {
        // A round time in the morning, or in an hour if it is needed during the day.
        sheet = AlarmSheet(alarm: AlarmSpec(hour: 7, minute: 30, sound: alarms.sound, snoozeMinutes: alarms.snoozeMinutes), isNew: true)
    }

    private func delete(_ alarm: AlarmSpec) {
        Task {
            do {
                try await alarms.delete(alarm.id)
                Haptics.soft()
                alarms.tell(alarm, "Eliminata") { try await $0.put(alarm) }
            } catch { banners.problem("Non riesco a eliminarla", "Riprova tra poco.") }
        }
    }
}

struct AlarmSheet: Identifiable {
    let alarm: AlarmSpec
    let isNew: Bool
    var id: UUID { alarm.id }
}

/// The twelve hours before the next alarm, from dusk to its dawn.
private struct NightArc: View {
    let next: Date?
    let now: Date
    let isEmpty: Bool

    private static let reach = 80.0

    var body: some View {
        GeometryReader { space in
            let radius = min(190, space.size.width * 172 / 393)
            let place = next.map { AlarmPlan.night(until: $0, now: now) }
            let center = CGPoint(x: space.size.width / 2, y: radius + 8)
            ZStack {
                if next != nil { dawn(at: point(Self.reach, radius - 6, center)) }
                ArcRuler(value: place, from: -Self.reach, to: Self.reach, ticks: 48, major: 4, phase: phase,
                         center: UnitPoint(x: 0.5, y: center.y / space.size.height), radius: radius)
                    .animation(Theme.Motion.needle, value: place)
                if let next { hours(next, place ?? 0, radius, center) }
                words.position(x: center.x, y: center.y - 44)
            }
        }
        .frame(height: 216)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// The long ticks fall on the hours.
    private var phase: Int {
        guard let next else { return 0 }
        let minute = Calendar.current.component(.minute, from: next)
        return Int((Double(60 - minute) / 15).rounded()) % 4
    }

    private func point(_ angle: Double, _ radius: CGFloat, _ center: CGPoint) -> CGPoint {
        let a = angle * .pi / 180
        return CGPoint(x: center.x + CGFloat(sin(a)) * radius, y: center.y - CGFloat(cos(a)) * radius)
    }

    private func hours(_ next: Date, _ place: Double, _ radius: CGFloat, _ center: CGPoint) -> some View {
        ForEach(AlarmPlan.hours(before: next), id: \.place) { hour, at in
            let angle = -Self.reach + 2 * Self.reach * at
            Text(String(format: "%02d", hour)).type(.note).fontWeight(.semibold).foregroundStyle(Theme.text3)
                .opacity(abs(at - place) * 2 * Self.reach < 9 ? 0 : 1)
                .position(point(angle, radius - 27, center))
        }
    }

    private func dawn(at point: CGPoint) -> some View {
        ZStack {
            RadialGradient(stops: [.init(color: Color(hex: 0x8FD6FF, opacity: 0.75), location: 0), .init(color: Color(hex: 0x2F86F6, opacity: 0.4), location: 0.25),
                                   .init(color: Color(hex: 0x1256FF, opacity: 0.12), location: 0.6), .init(color: .clear, location: 1)],
                           center: .center, startRadius: 0, endRadius: 130)
                .frame(width: 260, height: 260)
            LightCanvas { context, size in
                context.tube(Path { path in
                    path.move(to: CGPoint(x: 0, y: size.height / 2))
                    path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                }, width: 3)
            }
            .frame(width: 26, height: 8)
            .rotationEffect(.degrees(Self.reach - 90))
        }
        .position(point)
        .allowsHitTesting(false)
    }

    @ViewBuilder private var words: some View {
        VStack(spacing: 4) {
            if let next {
                Text("Suona tra").type(.secondary).foregroundStyle(Theme.text2)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ForEach(AlarmWords.countdown(to: next, now: now), id: \.unit) { part in
                        Text(part.number).type(.numeral(52)).foregroundStyle(Theme.text).contentTransition(.numericText())
                        Text(part.unit).type(.heading).fontWeight(.semibold).foregroundStyle(Theme.text2)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Text(AlarmWords.when(next, now: now)).type(.strong).foregroundStyle(Theme.light)
            } else {
                Text(isEmpty ? "Nessuna sveglia" : "Nessuna sveglia attiva").type(.subheading).foregroundStyle(Theme.text)
                Text(isEmpty ? "Aggiungi la prima con il tasto in alto" : "Accendine una qui sotto").type(.secondary).foregroundStyle(Theme.text2)
            }
        }
        .frame(maxWidth: 260)
        .multilineTextAlignment(.center)
    }

    private var spoken: String {
        guard let next else { return isEmpty ? "Nessuna sveglia" : "Nessuna sveglia attiva" }
        return "La prossima sveglia suona \(AgendaWords.until(next, now: now)), \(AlarmWords.when(next, now: now))"
    }
}

/// One alarm: its time, what it is for, and the switch that waits for the answer of iOS.
private struct AlarmRow: View {
    let alarm: AlarmSpec
    let isRefused: Bool
    let open: () -> Void
    @Environment(AlarmService.self) private var alarms
    @Environment(Banners.self) private var banners
    @State private var isBusy = false

    var body: some View {
        let isOn = alarm.enabled && !isRefused
        HStack(spacing: 12) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(AlarmWords.time(hour: alarm.hour, minute: alarm.minute)).type(.numeral(44)).foregroundStyle(isOn ? Theme.text : Theme.text3)
                    Text(alarm.enabled && isRefused ? "Non suonerà" : AlarmWords.line(alarm)).type(.secondary)
                        .foregroundStyle(alarm.enabled && isRefused ? Theme.redText : isOn ? Theme.text2 : Theme.text3)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Apre la sveglia")
            Toggle(isOn: Binding(get: { isOn }, set: set)) { EmptyView() }
                .toggleStyle(.neon)
                .fixedSize()
                .disabled(isBusy)
                .accessibilityLabel("Sveglia delle \(AlarmWords.time(hour: alarm.hour, minute: alarm.minute))")
        }
        .padding(.horizontal, Theme.margin)
    }

    private func set(_ on: Bool) {
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                try await alarms.setEnabled(alarm.id, on)
                if on, !alarms.isRefused, let next = AlarmPlan.next(alarm, after: Now.date) {
                    banners.show("Suona \(AgendaWords.until(next, now: Now.date))", AlarmWords.when(next, now: Now.date).firstUppercased, glyph: .alarms)
                }
            } catch { banners.problem("Non riesco ad accenderla", (error as? AlarmProblem)?.message) }
        }
    }
}

/// Drag to the left: a red key appears, or the row goes if the finger goes on.
private struct SwipeToDelete<Content: View>: View {
    let name: String
    let delete: () -> Void
    @ViewBuilder let content: Content
    @State private var offset: CGFloat = 0
    @State private var start: CGFloat = 0
    @State private var isPast = false

    private static var open: CGFloat { 104 }
    private static var far: CGFloat { 210 }

    init(name: String, delete: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.name = name
        self.delete = delete
        self.content = content()
    }

    var body: some View {
        content
            .contentShape(Rectangle())
            .offset(x: offset)
            .gesture(AxisPan(.horizontal, onPhase: move))
            .background(alignment: .trailing) {
                Button { finish() } label: { KeyLabel("Elimina", .trash).frame(width: max(0, -offset - 12)).clipped() }
                    .buttonStyle(.key(isPast ? .red : .quietRed, height: 50))
                    .padding(.trailing, Theme.margin - 8)
                    .opacity(offset < -30 ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .accessibilityAction(named: name, delete)
    }

    private func move(_ phase: AxisPan.Phase) {
        switch phase {
        case .began: start = offset
        case .moved(let distance, _):
            offset = min(0, start + distance.x)
            if (offset < -Self.far) != isPast {
                isPast.toggle()
                Haptics.threshold()
            }
        case .ended(let speed):
            if isPast { return finish() }
            withAnimation(Theme.Motion.list) { offset = offset + speed.x * 0.12 < -Self.open * 0.6 ? -Self.open : 0 }
        }
    }

    private func finish() {
        delete()
        withAnimation(Theme.Motion.list) { offset = 0 }
        isPast = false
    }
}
