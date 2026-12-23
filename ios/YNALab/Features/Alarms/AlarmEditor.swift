import SwiftUI

/// The time, the days and the name of an alarm.
struct AlarmEditor: View {
    let isNew: Bool
    @Environment(AlarmService.self) private var alarms
    @Environment(Banners.self) private var banners
    @Environment(\.dismiss) private var dismiss
    @State private var alarm: AlarmSpec
    @State private var isBusy = false
    @State private var problem: String?
    @State private var showsSounds = false
    @FocusState private var isNaming: Bool

    init(alarm: AlarmSpec, isNew: Bool) {
        self.isNew = isNew
        _alarm = State(initialValue: alarm)
    }

    var body: some View {
        SheetPage(isNew ? "Nuova sveglia" : "Sveglia", text: preview) {
            DatePicker("Ora", selection: time, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .environment(\.locale, Locale(identifier: "it_IT"))
                .frame(maxWidth: .infinity)
                .frame(height: 180)
                .clipped()
            VStack(alignment: .leading, spacing: 8) {
                WeekdayKeys(chosen: alarm.weekdays) { alarm.weekdays = $0 }
                Text(AlarmWords.days(alarm.weekdays).firstUppercased).type(.note).foregroundStyle(Theme.text2)
            }
            TextField(text: $alarm.label, prompt: .prompt("Nome, per esempio Lavoro")) { Text("Nome") }
                .focused($isNaming)
                .submitLabel(.done)
                .fieldFrame(focused: isNaming)
                .accessibilityIdentifier("alarm-name")
            RowGroup {
                Button { withAnimation(Theme.Motion.panel) { showsSounds.toggle() } } label: {
                    Row("Suoneria", glyph: .bell) { RowArrow(value: AlarmSounds.name(alarm.sound)) }
                }
                .buttonStyle(.plain)
                if showsSounds { Ringtones(chosen: alarm.sound) { alarm.sound = $0 } }
            }
            if let problem { Text(problem).type(.secondary).foregroundStyle(Theme.redText) }
            VStack(spacing: 10) {
                Button(action: save) { KeyLabel("Salva") }.buttonStyle(.key(.lit, busy: isBusy)).accessibilityIdentifier("save-alarm")
                if !isNew {
                    Button(action: delete) { KeyLabel("Elimina sveglia", .trash) }.buttonStyle(.key(.quietRed)).disabled(isBusy)
                }
            }
        }
    }

    /// "Suona domani alle 07:30, tra 8 ore e 12 minuti".
    private var preview: String {
        guard let next = AlarmPlan.next(alarm, after: Now.date) else { return "" }
        return "Suona \(AlarmWords.when(next, now: Now.date)), \(AgendaWords.until(next, now: Now.date))"
    }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: Now.date) ?? Now.date
        } set: { date in
            alarm.hour = Calendar.current.component(.hour, from: date)
            alarm.minute = Calendar.current.component(.minute, from: date)
        }
    }

    private func save() {
        guard !isBusy else { return }
        alarm.label = alarm.label.trimmingCharacters(in: .whitespacesAndNewlines)
        alarm.enabled = true
        isBusy = true
        problem = nil
        Task {
            defer { isBusy = false }
            do {
                try await alarms.put(alarm)
                Haptics.success()
                if !alarms.isRefused, let next = AlarmPlan.next(alarm, after: Now.date) {
                    banners.show("Suona \(AgendaWords.until(next, now: Now.date))", AlarmWords.when(next, now: Now.date).firstUppercased, glyph: .alarms)
                }
                dismiss()
            } catch {
                Haptics.warning()
                problem = ((error as? AlarmProblem) ?? .failed).message
            }
        }
    }

    private func delete() {
        let old = alarms.alarm(alarm.id) ?? alarm
        Task {
            do {
                try await alarms.delete(old.id)
                alarms.tell(old, "Eliminata") { try await $0.put(old) }
                dismiss()
            } catch { problem = "Non riesco a eliminarla. Riprova." }
        }
    }
}
