import SwiftData
import SwiftUI

struct AlarmsView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var model
    @Query(sort: [SortDescriptor(\AlarmEntry.hour), SortDescriptor(\AlarmEntry.minute)]) private var alarms: [AlarmEntry]
    @AppStorage("morningWithClaude") private var morningWithClaude = true
    @State private var editing: AlarmEntry?
    @State private var creating = false
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                NeonTitle(title: "Sveglie") {
                    Button { creating = true } label: { Image(systemName: "plus").font(.title2) }
                }
                NeonCaption(text: "Sveglia-chiamata")
                if alarms.isEmpty {
                    Text("Nessuna sveglia. Tocca + per aggiungerne una.")
                        .font(.subheadline).foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassCard(padding: 16)
                        .padding(.horizontal, 16)
                } else {
                    NeonGroup {
                        ForEach(Array(alarms.enumerated()), id: \.element.id) { index, alarm in
                            AlarmRow(alarm: alarm, first: index == 0) { on in
                                alarm.enabled = on
                                reschedule(alarm)
                            }
                            .onTapGesture { editing = alarm }
                            .contextMenu {
                                Button("Elimina", systemImage: "trash", role: .destructive) {
                                    AlarmScheduler.cancel(alarm.id)
                                    context.delete(alarm)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }

                NeonCaption(text: "Quando rispondi")
                NeonGroup {
                    NeonRow(title: "Buongiorno con Claude", first: true) {
                        Toggle("", isOn: $morningWithClaude).labelsHidden().tint(Theme.neon)
                    }
                    Button { model.overlay = .incomingAlarmCall(caller: "Claude") } label: {
                        NeonRow(title: "Prova sveglia", titleColor: Theme.neon)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                Text(morningWithClaude
                     ? "Rispondendo, Claude ti racconta la giornata, le chat di ieri o qualche notizia. Serve il PC acceso: altrimenti ti legge l'agenda."
                     : "Rispondendo, ti viene letta l'agenda di oggi.")
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 32).padding(.top, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let problem {
                    Text(problem).font(.footnote).foregroundStyle(Theme.danger).padding(.horizontal, 32).padding(.top, 8)
                }
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .sheet(item: $editing) { AlarmEditor(alarm: $0, onSave: reschedule) }
        .sheet(isPresented: $creating) { AlarmEditor(alarm: nil, onSave: reschedule) }
    }

    private func reschedule(_ alarm: AlarmEntry) {
        Task {
            do {
                try await AlarmScheduler.schedule(alarm)
                problem = nil
            } catch {
                problem = "Non riesco a programmare la sveglia: consenti le sveglie a YNA Lab in Impostazioni."
            }
        }
    }
}

struct AlarmRow: View {
    let alarm: AlarmEntry
    var first = false
    let onToggle: (Bool) -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%02d:%02d", alarm.hour, alarm.minute))
                    .font(.system(size: 50, weight: .light).monospacedDigit())
                    .foregroundStyle(alarm.enabled ? Theme.text : Theme.secondaryText)
                    .shadow(color: alarm.enabled ? Theme.neon.opacity(0.6) : .clear, radius: 10)
                Text("\(AlarmMath.describe(weekdays: alarm.weekdays)) · \(alarm.caller)")
                    .font(.subheadline).foregroundStyle(alarm.enabled ? Theme.text : Theme.secondaryText)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { alarm.enabled }, set: onToggle)).labelsHidden().tint(Theme.neon)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(Theme.separator).frame(height: 0.5).padding(.leading, 16) }
        }
        .contentShape(Rectangle())
    }
}

struct AlarmEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let alarm: AlarmEntry?
    let onSave: (AlarmEntry) -> Void

    @State private var time = Calendar.current.date(bySettingHour: 7, minute: 30, second: 0, of: .now)!
    @State private var weekdays: Set<Int> = []
    @State private var caller = "Claude"
    @State private var sound = AlarmSounds.all[0].file

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Ora", selection: $time, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                Section("Ripeti") {
                    HStack {
                        ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { d in
                            let on = weekdays.contains(d)
                            Button(String(AlarmMath.shortNames[d]!.prefix(1))) {
                                Theme.tap()
                                if on { weekdays.remove(d) } else { weekdays.insert(d) }
                            }
                            .font(.subheadline.weight(.bold))
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(on ? AnyShapeStyle(Theme.neon) : AnyShapeStyle(Theme.cell)))
                            .foregroundStyle(on ? Theme.background : Theme.text)
                            .buttonStyle(.plain)
                        }
                    }
                }
                Section("Chi ti chiama") {
                    TextField("Nome", text: $caller)
                }
                Section("Suoneria") {
                    Picker("Suoneria", selection: $sound) {
                        ForEach(AlarmSounds.all) { Text($0.name).tag($0.file) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(alarm == nil ? "Nuova sveglia" : "Modifica sveglia")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salva") { save() } }
            }
        }
        .onAppear {
            guard let alarm else { return }
            time = Calendar.current.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: .now)!
            weekdays = Set(alarm.weekdays)
            caller = alarm.caller
            sound = alarm.sound
        }
    }

    private func save() {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        let name = caller.trimmingCharacters(in: .whitespaces).isEmpty ? "Claude" : caller
        let target: AlarmEntry
        if let alarm {
            alarm.hour = c.hour ?? 7; alarm.minute = c.minute ?? 30
            alarm.weekdays = weekdays.sorted(); alarm.caller = name; alarm.sound = sound; alarm.enabled = true
            target = alarm
        } else {
            target = AlarmEntry(hour: c.hour ?? 7, minute: c.minute ?? 30, weekdays: weekdays.sorted(), caller: name, sound: sound)
            context.insert(target)
        }
        onSave(target)
        dismiss()
    }
}
