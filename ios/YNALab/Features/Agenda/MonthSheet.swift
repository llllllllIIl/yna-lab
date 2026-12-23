import SwiftUI

/// Looks at a month to go to a day, and switches on the calendar of the iPhone.
struct MonthSheet: View {
    let day: Date
    let go: (Date) -> Void
    @Environment(AgendaStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage("Vai a un giorno") {
            MonthGrid(chosen: day, count: { store.events(on: $0).count }) { date in
                go(date)
                dismiss()
            }
            RowGroup {
                Toggle(isOn: Binding(get: { store.phoneCalendar.isOn }, set: { on in Task { await store.phoneCalendar.turn(on) } })) {
                    Row("Calendario dell'iPhone", glyph: .iphone, detail: "Mostra anche i suoi impegni, senza cambiarli")
                }
                .toggleStyle(.neon)
                .padding(.trailing, 14)
            }
            if store.phoneCalendar.isOn, store.phoneCalendar.isRefused {
                VStack(alignment: .leading, spacing: 10) {
                    Text("L'iPhone non mi lascia leggere il calendario.").type(.secondary).foregroundStyle(Theme.redText)
                    Button { PhoneSettings.open() } label: { KeyLabel("Apri Impostazioni", .settings) }.buttonStyle(.key)
                }
            }
        }
    }
}

/// The days of a month, weeks from Monday, with a mark where there is something.
struct MonthGrid: View {
    let chosen: Date
    var count: (Date) -> Int = { _ in 0 }
    let pick: (Date) -> Void
    @State private var month: Date

    init(chosen: Date, count: @escaping (Date) -> Int = { _ in 0 }, pick: @escaping (Date) -> Void) {
        self.chosen = chosen
        self.count = count
        self.pick = pick
        _month = State(initialValue: Calendar.current.dateInterval(of: .month, for: chosen)?.start ?? chosen)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                IconKey(.back, "Mese prima") { turn(-1) }
                Spacer()
                Text(month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "it_IT"))).firstUppercased).type(.question).foregroundStyle(Theme.text)
                    .contentTransition(.numericText())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                IconKey(.next, "Mese dopo") { turn(1) }
            }
            HStack(spacing: 0) {
                ForEach(["lun", "mar", "mer", "gio", "ven", "sab", "dom"], id: \.self) { name in
                    Text(name).type(.tag).foregroundStyle(Theme.text3).frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            let weeks = Self.weeks(of: month, calendar: .current)
            // Always six rows, so that the sheet does not jump.
            Grid(horizontalSpacing: 0, verticalSpacing: 2) {
                ForEach(0..<6, id: \.self) { row in
                    GridRow {
                        ForEach(0..<7, id: \.self) { column in
                            if row < weeks.count, let date = weeks[row][column] { key(date) } else { Color.clear.frame(height: 44) }
                        }
                    }
                }
            }
            .id(month)
            .transition(.opacity)
        }
        .gesture(AxisPan(.horizontal) { phase in
            if case .ended(let speed) = phase, abs(speed.x) > 200 { turn(speed.x < 0 ? 1 : -1) }
        })
    }

    private func turn(_ step: Int) {
        Haptics.selection()
        withAnimation(.easeOut(duration: 0.18)) { month = Calendar.current.date(byAdding: .month, value: step, to: month) ?? month }
    }

    private func key(_ date: Date) -> some View {
        let isChosen = Calendar.current.isDate(date, inSameDayAs: chosen), isToday = Calendar.current.isDate(date, inSameDayAs: Now.date)
        let marks = count(date)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { pick(date) } label: {
            VStack(spacing: 2) {
                Text(date.formatted(.dateTime.day())).type(.strong).foregroundStyle(isToday && !isChosen ? Theme.light : Theme.text)
                HStack(spacing: 2) {
                    ForEach(0..<min(3, marks), id: \.self) { _ in RoundedRectangle(cornerRadius: 1).fill(isChosen ? Theme.core : Color(hex: 0x3E78DC)).frame(width: 3, height: 5) }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background { if isChosen { shape.fill(Theme.chosen).overlay { shape.strokeBorder(Theme.liveEdge, lineWidth: 1.2) } } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement()
        .accessibilityLabel(AgendaWords.day(date, now: Now.date) + (marks > 0 ? ", \(AgendaWords.count(marks))" : ""))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }

    /// Rows of seven from Monday; nil outside the month.
    static func weeks(of month: Date, calendar: Calendar) -> [[Date?]] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let empty = (calendar.component(.weekday, from: month) + 5) % 7
        var days: [Date?] = Array(repeating: nil, count: empty) + range.map { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
        while days.count % 7 != 0 { days.append(nil) }
        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<$0 + 7]) }
    }
}
