import SwiftUI

/// The hours of one day, with what happens in them.
struct DayPage: View {
    let day: Date
    let now: Date
    let open: (AgendaEvent) -> Void
    let new: (Date) -> Void
    @Environment(AgendaStore.self) private var store
    @ScaledMetric(relativeTo: .subheadline) private var hour: CGFloat = 68
    @State private var position = ScrollPosition()
    @State private var hold: Hold?
    /// The key under the finger also hears it leave: that was not a tap.
    @State private var letGoAt = Date.distantPast

    /// An appointment held by the finger.
    private struct Hold: Equatable {
        let event: AgendaEvent
        var start: Date
    }

    // From the left side of the screen.
    private static let left: CGFloat = 72
    private static let top: CGFloat = 16
    private static let least: CGFloat = 31

    var body: some View {
        let events = store.events(on: day)
        let whole = events.filter(\.isAllDay)
        VStack(spacing: 0) {
            if !whole.isEmpty {
                VStack(spacing: 6) { ForEach(whole) { WholeDayLine(event: $0, open: open) } }
                    .padding(.horizontal, Theme.margin)
                    .padding(.bottom, 6)
            }
            GeometryReader { space in
                ScrollView {
                    hours(events, width: space.size.width)
                        .frame(height: hour * 24 + Self.top + 130, alignment: .top)
                }
                .scrollPosition($position)
                .scrollDismissesKeyboard(.immediately)
                .onAppear { position.scrollTo(y: opening(events, height: space.size.height)) }
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                        Color.black
                    }
                }
            }
        }
    }

    private var calendar: Calendar { .current }
    private var isToday: Bool { calendar.isDate(day, inSameDayAs: now) }

    private func hours(_ events: [AgendaEvent], width: CGFloat) -> some View {
        let light: CGFloat? = isToday ? y(now) : nil
        let next = isToday ? lit(events) : nil
        let places = AgendaQueries.places(events, minimum: Double(Self.least / hour) * 3600)
        let room = max(100, width - Self.left - Theme.margin)
        return ZStack(alignment: .topLeading) {
            ForEach(0..<25, id: \.self) { index in
                HourRow(hour: index, height: hour, light: light.map { $0 - Self.top - CGFloat(index) * hour }).offset(y: Self.top + CGFloat(index) * hour)
            }
            ForEach(AgendaQueries.gaps(events, from: isToday ? now : nil), id: \.end) { gap in
                Button { new(AgendaQueries.quarter(after: gap.start, calendar: calendar)) } label: {
                    Text("Libero per \(AgendaWords.length(gap.duration))").type(.secondary).foregroundStyle(Theme.text2)
                        .padding(.leading, 14)
                        .frame(width: room, height: max(30, y(gap.end) - y(gap.start) - 12), alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Aggiunge un impegno qui")
                .offset(x: Self.left, y: y(gap.start) + 6)
            }
            ForEach(places, id: \.event.id) { box($0, room: room, isLit: $0.event == next) }
            if let light { NowLine(now: now).offset(y: light - 14) }
        }
        .frame(width: width, alignment: .topLeading)
    }

    private func box(_ place: AgendaQueries.Place, room: CGFloat, isLit: Bool) -> some View {
        let event = place.event
        let held = hold.flatMap { $0.event == event ? $0 : nil }
        let start = held?.start ?? event.start
        let from = y(max(start, day)), to = y(min(start.addingTimeInterval(event.end.timeIntervalSince(event.start)), AgendaQueries.day(day, calendar: calendar).end))
        let height = max(Self.least, to - from - 4)
        let width = place.columns == 1 || held != nil ? room : (room - 8) / 2
        return EventBox(event: event, start: start, height: height, isLit: isLit || held != nil, hasBox: place.columns == 1 && event.isOurs, others: place.hidden.count,
                        open: { if hold == nil, Date.now.timeIntervalSince(letGoAt) > 0.4 { open(event) } }, done: { withAnimation(Theme.Motion.list) { store.setDone(event, !event.done) } },
                        openOther: { if let other = place.hidden.first { open(other) } })
            .frame(width: width, height: height)
            .scaleEffect(held == nil ? 1 : 1.02)
            .shadow(color: .black.opacity(held == nil ? 0 : 0.5), radius: 14, y: 8)
            .gesture(HoldDrag(isOn: event.isOurs && event.start >= day) { drag(event, $0) })
            .overlay(alignment: .topLeading) { if held != nil { TimeTag(date: start).offset(x: -(Self.left - 10), y: -12) } }
            .offset(x: Self.left + CGFloat(held == nil ? place.column : 0) * (width + 8), y: from + 2)
            .zIndex(held == nil ? 0 : 2)
            .animation(Theme.Motion.press, value: start)
            .animation(Theme.Motion.press, value: held == nil)
    }

    private func drag(_ event: AgendaEvent, _ phase: HoldDrag.Phase) {
        switch phase {
        case .began:
            Haptics.threshold()
            hold = Hold(event: event, start: event.start)
        case .moved(let distance):
            let start = AgendaQueries.snapped(event.start, by: Double(distance / hour) * 3600, calendar: calendar)
            guard hold != nil, start != hold?.start else { return }
            Haptics.selection()
            hold?.start = start
        case .ended(let isDone):
            letGoAt = .now
            if let hold, isDone { store.move(event, to: hold.start) }
            withAnimation(Theme.Motion.panel) { hold = nil }
        }
    }

    /// By the clock on the wall, also on the days with 23 or 25 hours.
    private func y(_ date: Date) -> CGFloat {
        guard date > day else { return Self.top }
        guard calendar.isDate(date, inSameDayAs: day) else { return Self.top + hour * 24 }
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Self.top + hour * (CGFloat(parts.hour ?? 0) + CGFloat(parts.minute ?? 0) / 60 + CGFloat(parts.second ?? 0) / 3600)
    }

    private func lit(_ events: [AgendaEvent]) -> AgendaEvent? {
        switch AgendaQueries.moment(events, now: now) {
        case .next(let event), .current(let event): event
        case .nothing, .finished: nil
        }
    }

    /// Now at a third of the page; on the other days a little before the first appointment.
    private func opening(_ events: [AgendaEvent], height: CGFloat) -> CGFloat {
        let target = isToday ? y(now) - height * 0.3
            : (events.first { !$0.isAllDay && $0.start >= day }.map { y($0.start) - 30 } ?? Self.top + hour * 8 - 10)
        return min(max(0, target), max(0, hour * 24 + Self.top + 130 - height))
    }
}

/// An hour with its four quarters; the marks wake up near the light of now.
private struct HourRow: View {
    let hour: Int
    let height: CGFloat
    /// Of now, from the top of this row.
    let light: CGFloat?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color(hex: 0x122750)).frame(height: 1).padding(.leading, 72)
            // The tag of now covers the number.
            Text(String(format: "%02d", hour % 24)).type(.key).fontWeight(.medium).foregroundStyle(Theme.text2)
                .frame(width: 47, alignment: .trailing)
                .offset(y: -9)
                .opacity(light.map { abs($0) < 19 } ?? false ? 0 : 1)
            Canvas { context, _ in
                for quarter in 0..<(hour == 24 ? 1 : 4) {
                    let y = 0.5 + height * CGFloat(quarter) / 4
                    let near = light.map { Falloff.gauss(Double(y - $0), 17) } ?? 0
                    let length: CGFloat = (quarter == 0 ? 9 : 5) + 4 * near
                    let isPast = light.map { y <= $0 } ?? false
                    let color = (isPast ? Color(hex: 0x1766E8) : Theme.tick).mix(with: Theme.light, by: near)
                    context.stroke(Path { $0.move(to: CGPoint(x: 13, y: y)); $0.addLine(to: CGPoint(x: 13 - length, y: y)) }, with: .color(color), lineWidth: quarter == 0 ? 1.7 : 1.4)
                }
            }
            .frame(width: 13, height: height)
            .offset(x: 49)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The light of now, across the page.
private struct NowLine: View {
    let now: Date

    var body: some View {
        ZStack(alignment: .leading) {
            LightCanvas { context, size in
                context.index(Path { path in
                    path.move(to: CGPoint(x: 58, y: size.height / 2))
                    path.addLine(to: CGPoint(x: size.width + 8, y: size.height / 2))
                }, width: 2.2)
            }
            TimeTag(date: now).padding(.leading, 10)
        }
        .frame(height: 28)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("Adesso, \(AgendaWords.time(now))")
    }
}

private struct TimeTag: View {
    let date: Date

    var body: some View {
        Text(AgendaWords.time(date)).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(Theme.ink)
            .contentTransition(.numericText())
            .frame(width: 49, height: 24)
            .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(hex: 0x43BEFF)) }
    }
}

/// One appointment among the hours.
private struct EventBox: View {
    let event: AgendaEvent
    /// Where it is now, also while it is dragged.
    let start: Date
    let height: CGFloat
    let isLit: Bool
    let hasBox: Bool
    /// More appointments at the same time that found no room.
    let others: Int
    let open: () -> Void
    let done: () -> Void
    let openOther: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let end = start.addingTimeInterval(event.end.timeIntervalSince(event.start))
        Button(action: open) {
            VStack(alignment: .leading, spacing: 1) {
                if height < 44 {
                    HStack(spacing: 8) {
                        if event.priority { flag }
                        title
                        if !event.done { Text(AgendaWords.time(start)).type(.note).foregroundStyle(second).fixedSize() }
                    }
                } else {
                    title
                    Text(event.end == event.start ? AgendaWords.time(start) : "\(AgendaWords.time(start))–\(AgendaWords.time(end))").type(.note).foregroundStyle(second)
                        .contentTransition(.numericText())
                    if event.priority, height > 66 {
                        HStack(spacing: 6) {
                            flag
                            Text("Priorità alta").type(.tag)
                        }
                        .foregroundStyle(Theme.text)
                        .padding(.top, 2)
                    } else if let calendar = event.calendar, height > 66 {
                        Text(calendar).type(.note).foregroundStyle(Theme.text3).lineLimit(1)
                    }
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, hasBox ? 48 : 8)
            .padding(.top, height < 44 ? 0 : 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: height < 44 ? .leading : .topLeading)
            .background { shape.fill(fill) }
            .overlay { shape.strokeBorder(isLit ? Theme.liveEdge : event.isOurs ? Theme.edge : Theme.tick.opacity(0.5), style: StrokeStyle(lineWidth: isLit ? 1.2 : 1, dash: event.isOurs ? [] : [4, 3])) }
            .overlay(alignment: .leading) { if isLit { AttentionMark().padding(.vertical, 6).offset(x: -1.5) } }
            .clipShape(shape.inset(by: -12))
            .contentShape(shape)
        }
        .buttonStyle(HeldLight())
        .overlay(alignment: height < 70 ? .trailing : .topTrailing) { if hasBox { checkBox } }
        .overlay(alignment: .bottomTrailing) {
            if others > 0 {
                Button(action: openOther) { Tag("+\(others)", isLit: true).padding(8).contentShape(Rectangle()) }.buttonStyle(.plain)
                    .accessibilityLabel(others == 1 ? "Un altro impegno alla stessa ora" : "Altri \(others) impegni alla stessa ora")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: event.done ? "Segna da fare" : "Segna come fatto", done)
    }

    private var title: some View {
        Text(event.title).type(.speech(16)).foregroundStyle(event.done ? Theme.text2 : Theme.text)
            .lineLimit(height > 88 ? 2 : 1)
            .accessibilityLabel(spoken)
    }

    private var flag: some View { Icon(.flag, size: 15).foregroundStyle(event.done ? Theme.text2 : Theme.text) }
    private var second: Color { isLit ? Theme.textOnLight : Theme.text2 }

    private var fill: AnyShapeStyle {
        if event.done { return AnyShapeStyle(Color(hex: 0x061029, opacity: 0.9)) }
        if isLit { return AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x15428F), Color(hex: 0x0D2C69)], startPoint: .top, endPoint: .bottom)) }
        return AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x0B1F4B), Color(hex: 0x081737)], startPoint: .top, endPoint: .bottom))
    }

    private var spoken: String {
        var words = "\(event.title), dalle \(AgendaWords.time(event.start)) alle \(AgendaWords.time(event.end))"
        if event.priority { words += ", priorità alta" }
        if event.done { words += ", fatto" }
        if let calendar = event.calendar { words += ", dal calendario \(calendar)" }
        return words
    }

    private var checkBox: some View { DoneBox(isDone: event.done, isLit: isLit, title: event.title, action: done).padding(.trailing, 1).padding(.top, height < 70 ? 0 : 4) }
}

/// Done or not, on an area large enough for a finger.
struct DoneBox: View {
    let isDone: Bool
    var isLit = false
    let title: String
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button {
            Haptics.selection()
            action()
        } label: {
            shape.fill(isDone ? AnyShapeStyle(Theme.chosen) : AnyShapeStyle(Color.clear))
                .overlay { shape.strokeBorder(isDone ? Theme.liveEdge : isLit ? Theme.light : Theme.keyEdge, lineWidth: 1.5) }
                .overlay { if isDone { Icon(.check, size: 16).foregroundStyle(.white) } }
                .frame(width: 24, height: 24)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) fatto")
        .accessibilityAddTraits(isDone ? [.isButton, .isSelected] : .isButton)
    }
}

private struct WholeDayLine: View {
    let event: AgendaEvent
    let open: (AgendaEvent) -> Void
    @Environment(AgendaStore.self) private var store

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
        HStack(spacing: 0) {
            Button { open(event) } label: {
                HStack(spacing: 8) {
                    if event.priority { Icon(.flag, size: 15).foregroundStyle(Theme.text) }
                    Text(event.title).type(.key).foregroundStyle(event.done ? Theme.text2 : Theme.text).lineLimit(1)
                    Spacer(minLength: 8)
                    Text("Tutto il giorno").type(.note).foregroundStyle(Theme.text2)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(HeldLight())
            if event.isOurs { DoneBox(isDone: event.done, title: event.title) { store.setDone(event, !event.done) }.frame(height: 34) }
        }
        .background { shape.fill(event.done ? Color(hex: 0x061029) : Color(hex: 0x0B1F4B)) }
        .overlay { shape.strokeBorder(Theme.edge, lineWidth: 1) }
    }
}

/// A little more light under the finger.
private struct HeldLight: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.brightness(configuration.isPressed ? 0.07 : 0).animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

/// Hold, then drag up or down; before the hold the page scrolls as usual.
private struct HoldDrag: UIGestureRecognizerRepresentable {
    enum Phase {
        case began
        case moved(CGFloat)
        /// false: interrupted, nothing must change.
        case ended(Bool)
    }

    var isOn = true
    let onPhase: (Phase) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var start: CGFloat = 0

        /// The box is also a key, which would keep the finger for itself. The page instead stays still during the hold.
        func gestureRecognizer(_ press: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { !(other is UIPanGestureRecognizer) }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.3
        press.delegate = context.coordinator
        press.isEnabled = isOn
        return press
    }

    func updateUIGestureRecognizer(_ press: UILongPressGestureRecognizer, context: Context) { press.isEnabled = isOn }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        let y = context.converter.location(in: .global).y
        switch press.state {
        case .began:
            context.coordinator.start = y
            onPhase(.began)
        case .changed: onPhase(.moved(y - context.coordinator.start))
        case .ended: onPhase(.ended(true))
        case .cancelled, .failed: onPhase(.ended(false))
        default: break
        }
    }
}
