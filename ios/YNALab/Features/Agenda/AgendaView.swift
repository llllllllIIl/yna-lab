import SwiftUI

/// The days, one beside the other: the week above, the hours below, and a field to add something with plain words.
struct AgendaView: View {
    @Environment(AgendaStore.self) private var store
    @Environment(Router.self) private var router
    /// Days from the one the app was opened on.
    @State private var place: Int? = 0
    @State private var origin = Calendar.current.startOfDay(for: Now.date)
    @State private var sheet: AgendaSheet?

    private static let reach = -400...800

    var body: some View {
        // The time that passes moves the light of now and changes the day at midnight.
        TimelineView(.periodic(from: .now, by: 15)) { _ in content(now: Now.date) }
            .page()
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .month: MonthSheet(day: day) { go(to: $0) }
                case .event(let event): EventSheet(event: event) { go(to: $0) }
                case .new(let entry): EventSheet(new: entry) { go(to: $0) }
                case .phone(let event): PhoneEventSheet(event: event)
                }
            }
            .onChange(of: router.request, initial: true) { if router.take(.newAppointment) { new(at: nil) } }
            .onChange(of: router.topRequests) { if router.tab == .agenda { go(to: Now.date) } }
            .onChange(of: store.dayToOpen, initial: true) { _, day in
                guard let day else { return }
                store.dayToOpen = nil
                go(to: day)
            }
            .onAppear(perform: showStep)
    }

    private func content(now: Date) -> some View {
        VStack(spacing: 0) {
            header(now: now)
            WeekStrip(day: day, now: now) { go(to: $0) }
            MomentLine(day: day, now: now) { go(to: $0) }
            days(now: now)
        }
        .overlay(alignment: .bottom) { QuickAdd(day: day) { go(to: $0) }.risesWithKeyboard() }
        .onChange(of: Calendar.current.startOfDay(for: now)) { old, new in if day == old { go(to: new) } }
    }

    private var day: Date { date(place ?? 0) }
    private func date(_ place: Int) -> Date { Calendar.current.date(byAdding: .day, value: place, to: origin) ?? origin }

    private func go(to date: Date) {
        let new = Calendar.current.dateComponents([.day], from: origin, to: Calendar.current.startOfDay(for: date)).day ?? 0
        guard Self.reach.contains(new), new != place else { return }
        // A long way is not worth crossing.
        if abs(new - (place ?? 0)) <= 7 { withAnimation(Theme.Motion.panel) { place = new } } else { place = new }
    }

    private func header(now: Date) -> some View {
        let count = store.events(on: day).count
        return SectionHeader("Agenda", status: "\(AgendaWords.day(day, now: now)), \(AgendaWords.count(count))") {
            if !Calendar.current.isDate(day, inSameDayAs: now) {
                Button { go(to: now) } label: { Text("Oggi").type(.key).padding(.horizontal, 14) }
                    .buttonStyle(.key(.normal, height: 44))
                    .transition(.opacity)
            }
            IconKey(.agenda, "Mese") { sheet = .month }
        }
        .animation(.easeOut(duration: 0.18), value: day)
    }

    private func days(now: Date) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(Self.reach, id: \.self) { place in
                    DayPage(day: date(place), now: now, open: open, new: { new(at: $0) })
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $place)
        .onChange(of: place) { Haptics.selection() }
    }

    private func open(_ event: AgendaEvent) { sheet = event.isOurs ? .event(event) : .phone(event) }

    private func new(at start: Date?) {
        let start = start ?? AgendaView.firstHour(on: day, now: Now.date)
        sheet = .new(AgendaEntry(title: "", start: start, end: start.addingTimeInterval(3600)))
    }

    /// The next full hour today, nine in the morning on the other days.
    static func firstHour(on day: Date, now: Date, calendar: Calendar = .current) -> Date {
        let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        guard calendar.isDate(day, inSameDayAs: now) else { return morning }
        let hour = calendar.component(.hour, from: now)
        guard hour < 23 else { return calendar.date(byAdding: .day, value: 1, to: morning) ?? morning }
        return calendar.date(bySettingHour: hour + 1, minute: 0, second: 0, of: day) ?? morning
    }

    /// For the automatic pictures.
    private func showStep() {
        switch LaunchOptions.step {
        case "tomorrow": place = 1
        case "empty": place = 2
        case "month": sheet = .month
        case "event": sheet = store.events(on: day).first { !$0.done }.map(AgendaSheet.event)
        case "repeated": sheet = store.events(on: day).first { $0.repeats }.map(AgendaSheet.event)
        default: break
        }
    }
}

enum AgendaSheet: Identifiable {
    case month
    case event(AgendaEvent)
    case new(AgendaEntry)
    /// One of the iPhone's calendar: only to read.
    case phone(AgendaEvent)

    var id: String {
        switch self {
        case .month: "month"
        case .event(let event), .phone(let event): event.id
        case .new: "new"
        }
    }
}

/// The week with the day on the page; a swipe brings the others.
private struct WeekStrip: View {
    let day: Date
    let now: Date
    let pick: (Date) -> Void
    @Environment(AgendaStore.self) private var store
    @State private var week: Int? = 0
    @State private var origin = Self.monday(of: Now.date)

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(-57...114, id: \.self) { week in
                    row(date(week)).padding(.horizontal, Theme.margin - 2).containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $week)
        .frame(height: 64)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: day, initial: true) { _, day in
            let new = place(of: day)
            guard new != week else { return }
            if abs(new - (week ?? 0)) == 1 { withAnimation(Theme.Motion.panel) { week = new } } else { week = new }
        }
        .onChange(of: week) { _, week in
            // The same day of the other week.
            guard let week, week != place(of: day), let new = Calendar.current.date(byAdding: .day, value: (week - place(of: day)) * 7, to: day) else { return }
            pick(new)
        }
    }

    private func row(_ monday: Date) -> some View {
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 7, to: monday) ?? monday
        let events = store.events(in: DateInterval(start: monday, end: end))
        return HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                let date = calendar.date(byAdding: .day, value: index, to: monday) ?? monday
                let range = AgendaQueries.day(date, calendar: calendar)
                DayKey(date: date, count: events.count { $0.start < range.end && max($0.end, $0.start.addingTimeInterval(1)) > range.start },
                       isChosen: calendar.isDate(date, inSameDayAs: day), isToday: calendar.isDate(date, inSameDayAs: now)) { pick(date) }
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func date(_ week: Int) -> Date { Calendar.current.date(byAdding: .day, value: week * 7, to: origin) ?? origin }

    private func place(of day: Date) -> Int {
        let days = Calendar.current.dateComponents([.day], from: origin, to: Calendar.current.startOfDay(for: day)).day ?? 0
        return Int((Double(days) / 7).rounded(.down))
    }

    static func monday(of date: Date) -> Date {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
    }
}

/// One day of the week: its name, its number and a mark for each appointment.
private struct DayKey: View {
    let date: Date
    let count: Int
    let isChosen: Bool
    let isToday: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous)
        Button(action: action) {
            VStack(spacing: 1) {
                Text(date.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "it_IT")))).type(.tag)
                    .foregroundStyle(isChosen ? Theme.textOnLight : Theme.text2)
                Text(date.formatted(.dateTime.day())).type(.subheading).foregroundStyle(isToday && !isChosen ? Theme.light : Theme.text)
                HStack(spacing: 3) {
                    ForEach(0..<min(3, count), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 1).fill(isChosen ? Theme.core : Color(hex: 0x3E78DC)).frame(width: 3, height: 6)
                    }
                }
                .frame(height: 6)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: 50)
            .frame(height: 62)
            .background { if isChosen { shape.fill(Theme.chosen).overlay { shape.strokeBorder(Theme.liveEdge, lineWidth: 1.2) }.glow(radius: 9, opacity: 0.4) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement()
        .accessibilityLabel("\(isToday ? "Oggi, " : "")\(AgendaWords.day(date, now: Now.date)), \(AgendaWords.count(count))")
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// How the day is going, in one line.
private struct MomentLine: View {
    let day: Date
    let now: Date
    let go: (Date) -> Void
    @Environment(AgendaStore.self) private var store

    var body: some View {
        let events = store.events(on: day)
        Group {
            if Calendar.current.isDate(day, inSameDayAs: now) { today(events) } else { other(events) }
        }
        .type(.secondary)
        .foregroundStyle(Theme.text)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .padding(.horizontal, Theme.margin)
        .padding(.top, 4)
        .animation(.easeOut(duration: 0.2), value: day)
    }

    @ViewBuilder private func today(_ events: [AgendaEvent]) -> some View {
        switch AgendaQueries.moment(events, now: now) {
        case .next(let event): Text("Il prossimo inizia \(Text(AgendaWords.until(event.start, now: now)).foregroundStyle(Theme.light).fontWeight(.semibold))")
        case .current(let event): Text("Adesso: \(Text(event.title).fontWeight(.semibold)), finisce \(AgendaWords.at(event.end))")
        case .finished: Text("Per oggi hai finito")
        case .nothing: later("Giornata libera")
        }
    }

    @ViewBuilder private func other(_ events: [AgendaEvent]) -> some View {
        if let first = events.first(where: { !$0.isAllDay }) {
            Text(day < now ? "Il primo era \(AgendaWords.at(first.start))" : "Si comincia \(Text(AgendaWords.at(first.start)).foregroundStyle(Theme.light).fontWeight(.semibold))")
        } else if events.isEmpty { later("Giornata libera") } else { Text("Nessun orario da rispettare") }
    }

    /// An empty day tells where the next appointment is.
    @ViewBuilder private func later(_ words: String) -> some View {
        let start = AgendaQueries.day(day, calendar: .current).end
        if let next = store.events(in: DateInterval(start: start, duration: 60 * 86400)).first(where: { $0.start >= start && !$0.done }) {
            Button { go(next.start) } label: {
                Text("\(words), poi \(Text("\(next.title) \(AgendaWords.near(next.start, now: now))").foregroundStyle(Theme.light).fontWeight(.semibold))")
                    .frame(minHeight: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else { Text(words) }
    }
}

/// Adds an appointment written or said in plain words, and shows what was understood while writing.
private struct QuickAdd: View {
    let day: Date
    let go: (Date) -> Void
    @Environment(AgendaStore.self) private var store
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        let entry = QuickEntry(text, now: Now.date, day: day)
        VStack(spacing: 8) {
            if !text.trimmingCharacters(in: .whitespaces).isEmpty { understood(entry).transition(.move(edge: .bottom).combined(with: .opacity)) }
            HStack(spacing: 12) {
                Button { if let entry { add(entry) } else { isFocused = true } } label: {
                    Icon(.plus, size: 22).foregroundStyle(Theme.light).frame(width: 34, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Aggiungi un impegno")
                TextField(text: $text, prompt: .prompt("Es. dentista giovedì alle 15")) { Text("Nuovo impegno") }
                    .focused($isFocused)
                    .submitLabel(.done)
                    .onSubmit { if let entry { add(entry) } }
                    .accessibilityIdentifier("quick-add")
                DictationKey($text)
            }
            .padding(.leading, -6)
            .padding(.trailing, -11)
            .fieldFrame(focused: isFocused)
        }
        .padding(.horizontal, Theme.margin)
        .padding(.bottom, 14)
        .background { LinearGradient(colors: [Theme.night.opacity(0), Theme.night.opacity(0.9)], startPoint: .top, endPoint: .bottom).padding(.top, -26).allowsHitTesting(false) }
        .animation(Theme.Motion.panel, value: text.isEmpty)
        .onAppear { if LaunchOptions.step == "quick" { text = "Dentista giovedì alle 15 e 30" } }
    }

    private func understood(_ entry: QuickEntry?) -> some View {
        HStack(spacing: 10) {
            Icon(.agenda, size: 20).foregroundStyle(entry == nil ? Theme.text3 : Theme.light)
            Text(entry?.preview(now: Now.date) ?? "Scrivi anche che impegno è").type(.secondary).foregroundStyle(entry == nil ? Theme.text2 : Theme.text)
                .lineLimit(2).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            if let entry {
                Button { add(entry) } label: { Text("Aggiungi").type(.key).padding(.horizontal, 14) }
                    .buttonStyle(.key(.lit, height: 44))
                    .accessibilityIdentifier("quick-add-confirm")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 56)
        .panel(live: entry != nil)
        .background { RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous).fill(Color(hex: 0x050F2C, opacity: 0.96)) }
    }

    private func add(_ entry: QuickEntry) {
        store.add(entry)
        text = ""
        isFocused = false
        go(entry.start)
    }
}
