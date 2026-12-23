import SwiftUI

/// Everything about one appointment, new or already there.
struct EventSheet: View {
    /// nil: a new one.
    private let event: AgendaEvent?
    /// The page goes to the day of what was saved.
    private let go: (Date) -> Void
    @Environment(AgendaStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var entry: AgendaEntry
    @State private var old: AgendaEntry?
    @State private var editor: Editor?
    @State private var asks: Question?
    @FocusState private var focus: Field?

    private enum Field { case title, notes }
    /// The date or the hour that is open under its row.
    private enum Editor { case startDay, startTime, endDay, endTime, until }
    private enum Question { case save, delete }

    init(event: AgendaEvent, go: @escaping (Date) -> Void) {
        self.event = event
        self.go = go
        _entry = State(initialValue: AgendaEntry(title: event.title, start: event.start, end: event.end))
    }

    init(new entry: AgendaEntry, go: @escaping (Date) -> Void) {
        event = nil
        self.go = go
        _entry = State(initialValue: entry)
    }

    var body: some View {
        SheetPage(event == nil ? "Nuovo impegno" : "Impegno") {
            TextField(text: $entry.title, prompt: .prompt("Che impegno è?"), axis: .vertical) { Text("Titolo") }
                .lineLimit(1...3)
                .focused($focus, equals: .title)
                .padding(.vertical, 12)
                .fieldFrame(focused: focus == .title)
                .accessibilityIdentifier("event-title")
            times
            repeats
            RowGroup {
                Toggle(isOn: $entry.priority) { Row("Priorità alta", glyph: .flag) }.toggleStyle(.neon).padding(.trailing, 14)
                Menu {
                    ForEach(reminders, id: \.self) { minutes in
                        Button { toggleReminder(minutes) } label: { if entry.plan.reminders.contains(minutes) { Label(words(minutes), systemImage: "checkmark") } else { Text(words(minutes)) } }
                    }
                    if !entry.plan.reminders.isEmpty { Button("Nessun avviso") { entry.plan.reminders = [] } }
                } label: {
                    Row("Avviso", glyph: .bell) { RowArrow(value: entry.plan.reminders.isEmpty ? "Nessuno" : entry.plan.reminders.sorted().map(words).joined(separator: ", ")) }
                }
            }
            TextField(text: $entry.notes, prompt: .prompt("Note, indirizzo, cose da portare"), axis: .vertical) { Text("Note") }
                .lineLimit(2...6)
                .focused($focus, equals: .notes)
                .padding(.vertical, 12)
                .fieldFrame(focused: focus == .notes)
            keys
        }
        .onAppear {
            // The whole appointment, on the day that was touched.
            guard let event, let whole = store.entry(event.entry) else { return focus = event == nil ? .title : nil }
            old = whole
            entry = ClaudeAgenda.day(whole, event)
        }
        .confirmationDialog(asks == .delete ? "Questo impegno si ripete. Quale elimino?" : "Questo impegno si ripete. Quale cambio?",
                            isPresented: Binding(get: { asks != nil }, set: { if !$0 { asks = nil } }), titleVisibility: .visible) {
            let question = asks
            Button("Solo questo") { question == .delete ? delete(.onlyThis) : save(.onlyThis) }
            Button("Questo e i successivi") { question == .delete ? delete(.following) : save(.following) }
            if question == .delete { Button("Tutti", role: .destructive) { delete(.all) } }
        }
    }

    // MARK: When

    private var times: some View {
        RowGroup {
            Toggle(isOn: Binding(get: { entry.plan.allDay }, set: setAllDay)) { Row("Tutto il giorno", glyph: .agenda) }.toggleStyle(.neon).padding(.trailing, 14)
            when("Inizio", entry.start, day: .startDay, time: .startTime) { setStart($0) }
            when("Fine", lastMoment, day: .endDay, time: .endTime) { setEnd($0) }
        }
    }

    /// The last day of a whole-day appointment, not the midnight after.
    private var lastMoment: Date { entry.plan.allDay ? entry.end.addingTimeInterval(-1) : entry.end }

    private func when(_ title: String, _ date: Date, day: Editor, time: Editor, set: @escaping (Date) -> Void) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).type(.strong).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                key(AgendaWords.near(date, now: Now.date).firstUppercased, day)
                if !entry.plan.allDay { key(AgendaWords.time(date), time) }
            }
            .padding(.leading, 50)
            .padding(.trailing, 10)
            .frame(minHeight: 56)
            if editor == day {
                MonthGrid(chosen: date) { new in
                    let clock = Calendar.current.dateComponents([.hour, .minute], from: date)
                    set(Calendar.current.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: new) ?? new)
                    withAnimation(Theme.Motion.panel) { editor = nil }
                }
                .padding(10)
            } else if editor == time {
                DatePicker(title, selection: Binding(get: { date }, set: set), displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "it_IT"))
                    .frame(maxWidth: .infinity)
                    .frame(height: 160)
                    .clipped()
            }
        }
    }

    private func key(_ words: String, _ which: Editor) -> some View {
        Button {
            focus = nil
            withAnimation(Theme.Motion.panel) { editor = editor == which ? nil : which }
        } label: { Text(words).type(.key).lineLimit(1).padding(.horizontal, 12).contentTransition(.numericText()) }
            .buttonStyle(.key(editor == which ? .chosen : .normal, height: 44))
    }

    private func setAllDay(_ on: Bool) {
        let calendar = Calendar.current
        editor = nil
        entry.plan.allDay = on
        entry.plan.reminders = []
        if on {
            entry.start = calendar.startOfDay(for: entry.start)
            entry.end = AgendaQueries.day(max(entry.start, entry.end.addingTimeInterval(-1)), calendar: calendar).end
        } else {
            entry.start = AgendaView.firstHour(on: entry.start, now: Now.date)
            entry.end = entry.start.addingTimeInterval(3600)
        }
    }

    /// The end follows the start.
    private func setStart(_ date: Date) {
        let length = entry.end.timeIntervalSince(entry.start)
        entry.start = entry.plan.allDay ? Calendar.current.startOfDay(for: date) : date
        entry.end = entry.start.addingTimeInterval(length)
    }

    private func setEnd(_ date: Date) {
        if entry.plan.allDay { return entry.end = AgendaQueries.day(max(date, entry.start), calendar: .current).end }
        // Before the start: it ends on the day after.
        entry.end = date > entry.start ? date : Calendar.current.isDate(date, inSameDayAs: entry.start) && date < entry.start
            ? Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date : entry.start.addingTimeInterval(3600)
    }

    // MARK: Repeating

    private var repeats: some View {
        RowGroup {
            Menu {
                ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
                    Button(AgendaWords.recurrence(choice)) { withAnimation(Theme.Motion.panel) { entry.plan.recurrence = choice.map { keepingEnd($0) } } }
                }
            } label: {
                Row("Si ripete", glyph: .repeat) { RowArrow(value: entry.plan.recurrence == nil ? "Mai" : AgendaWords.recurrence(withoutEnd)) }
            }
            if entry.plan.recurrence?.unit == .week { weekdays }
            if entry.plan.recurrence != nil { until }
        }
    }

    private var weekday: Int { Calendar.current.component(.weekday, from: entry.start) }

    private var choices: [Recurrence?] {
        [nil, Recurrence(.day), Recurrence(.week, weekdays: [2, 3, 4, 5, 6]), Recurrence(.week, weekdays: [weekday]), Recurrence(.week, every: 2, weekdays: [weekday]),
         Recurrence(.month), Recurrence(.year)]
    }

    private var withoutEnd: Recurrence? {
        var recurrence = entry.plan.recurrence
        recurrence?.until = nil
        return recurrence
    }

    private func keepingEnd(_ new: Recurrence) -> Recurrence {
        var new = new
        new.until = entry.plan.recurrence?.until
        return new
    }

    private var weekdays: some View {
        let chosen = entry.plan.recurrence?.weekdays ?? []
        return WeekdayKeys(chosen: chosen.isEmpty ? [weekday] : chosen) { days in
            // At least one day must stay.
            if !days.isEmpty { entry.plan.recurrence?.weekdays = days }
        }
        .padding(10)
    }

    private var until: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Finisce").type(.strong).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                if entry.plan.recurrence?.until != nil {
                    Button { entry.plan.recurrence?.until = nil } label: { Text("Mai").type(.key).padding(.horizontal, 12) }.buttonStyle(.key(.normal, height: 44))
                }
                key(entry.plan.recurrence?.until.map { AgendaWords.near($0, now: Now.date).firstUppercased } ?? "Mai", .until)
            }
            .padding(.leading, 50)
            .padding(.trailing, 10)
            .frame(minHeight: 56)
            if editor == .until {
                MonthGrid(chosen: entry.plan.recurrence?.until ?? entry.start) { date in
                    entry.plan.recurrence?.until = max(date, entry.start)
                    withAnimation(Theme.Motion.panel) { editor = nil }
                }
                .padding(10)
            }
        }
    }

    // MARK: Reminders

    private var reminders: [Int] { entry.plan.allDay ? [0, 1440] : [0, 5, 10, 30, 60, 120, 1440] }

    private func words(_ minutes: Int) -> String {
        entry.plan.allDay ? (minutes == 0 ? "Il giorno stesso alle 9" : "Il giorno prima alle 9") : AgendaWords.reminder(minutes)
    }

    private func toggleReminder(_ minutes: Int) {
        if let index = entry.plan.reminders.firstIndex(of: minutes) { entry.plan.reminders.remove(at: index) } else {
            entry.plan.reminders.append(minutes)
            store.askForReminders()
        }
    }

    // MARK: Saving

    private var isReady: Bool { !entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Nothing to ask when the days of the series change: that touches the series.
    private var asksWhich: Bool { old?.plan.recurrence != nil && old?.plan.recurrence == entry.plan.recurrence }

    private var keys: some View {
        VStack(spacing: 10) {
            Button { asksWhich ? asks = .save : save(.following) } label: { KeyLabel(event == nil ? "Aggiungi" : "Salva") }
                .buttonStyle(.key(.lit))
                .disabled(!isReady)
                .accessibilityIdentifier("save-event")
            if let event {
                HStack(spacing: 10) {
                    Button {
                        store.setDone(event, !event.done)
                        dismiss()
                    } label: { KeyLabel(event.done ? "Da rifare" : "Fatto", event.done ? .undo : .check) }
                        .buttonStyle(.key)
                    Button { event.repeats ? asks = .delete : delete(.all) } label: { KeyLabel("Elimina", .trash) }
                        .buttonStyle(.key(.quietRed))
                        .accessibilityIdentifier("delete-event")
                }
            }
        }
    }

    private func save(_ scope: AgendaStore.Scope) {
        entry.title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSaved = store.attempt {
            if let event { try store.change(event, to: entry, scope: scope) } else { try store.put(entry) }
        }
        guard isSaved else { return }
        Haptics.success()
        go(entry.start)
        dismiss()
    }

    private func delete(_ scope: AgendaStore.Scope) {
        guard let event else { return }
        store.remove(event, scope: scope)
        dismiss()
    }
}

/// Seven keys, Monday first.
struct WeekdayKeys: View {
    /// Numbers of `Calendar`, 1 = Sunday.
    let chosen: [Int]
    let change: ([Int]) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(AgendaWords.week, id: \.self) { day in
                let isOn = chosen.contains(day)
                let name = AgendaWords.weekdays[day] ?? ""
                Button {
                    Haptics.selection()
                    change(isOn ? chosen.filter { $0 != day } : chosen + [day])
                } label: { Text(name.prefix(3)).type(.tag).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity) }
                    .buttonStyle(.key(isOn ? .chosen : .normal, height: 44))
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// One appointment of the iPhone's calendar: it is changed there.
struct PhoneEventSheet: View {
    let event: AgendaEvent

    var body: some View {
        SheetPage(event.title, text: words) {
            if !event.notes.isEmpty { Text(event.notes).type(.body).foregroundStyle(Theme.text).textSelection(.enabled) }
            Text("Viene dal calendario «\(event.calendar ?? "")» dell'iPhone. Per cambiarlo apri l'app Calendario.").type(.note).foregroundStyle(Theme.text2)
        }
    }

    private var words: String {
        let day = AgendaWords.near(event.start, now: Now.date).firstUppercased
        return event.isAllDay ? "\(day), tutto il giorno" : "\(day), \(AgendaWords.time(event.start))–\(AgendaWords.time(event.end))"
    }
}
