import SwiftData
import SwiftUI

struct AlarmsView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var model
    @Query(sort: [SortDescriptor(\AlarmEntry.hour), SortDescriptor(\AlarmEntry.minute)]) private var alarms: [AlarmEntry]
    @State private var editing: AlarmEntry?
    @State private var creating = false
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(title: "Sveglie", subtitle: "Suonano come una chiamata")
            ScrollView {
                VStack(spacing: 12) {
                    previewCard
                    ForEach(alarms) { alarm in
                        AlarmRow(alarm: alarm) { on in
                            alarm.enabled = on
                            reschedule(alarm)
                        }
                        .onTapGesture { editing = alarm }
                        .contextMenu {
                            Button("Elimina", systemImage: "trash", role: .destructive) {
                                AlarmScheduler.cancel(alarm.id)
                                withAnimation(Theme.spring) { context.delete(alarm) }
                            }
                        }
                    }
                    if let problem {
                        Text(problem).font(.footnote).foregroundStyle(Theme.danger).glassCard(padding: 12)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 90)
            }
            .scrollIndicators(.hidden)
        }
        .overlay(alignment: .bottomTrailing) {
            Button { creating = true } label: {
                Image(systemName: "plus").font(.title2.weight(.bold)).foregroundStyle(.black)
                    .frame(width: 58, height: 58).background(Circle().fill(Theme.gradient))
                    .shadow(color: Theme.accent.opacity(0.7), radius: 16)
            }
            .buttonStyle(.pressable)
            .padding(20)
        }
        .sheet(item: $editing) { AlarmEditor(alarm: $0, onSave: reschedule) }
        .sheet(isPresented: $creating) { AlarmEditor(alarm: nil, onSave: reschedule) }
    }

    private var previewCard: some View {
        HStack(spacing: 14) {
            AvatarView(mouth: 0, speaking: false, listening: true, size: 54)
                .frame(width: 80, height: 80)
            VStack(alignment: .leading, spacing: 4) {
                Text("Sveglia chiamata").font(.headline).foregroundStyle(Theme.text)
                Text("All'ora scelta il telefono squilla come una chiamata. Rispondi e senti il briefing della giornata.")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
        .glassCard(padding: 14, tint: Theme.accent)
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
    let onToggle: (Bool) -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(format: "%02d:%02d", alarm.hour, alarm.minute))
                    .font(.system(size: 40, weight: .light, design: .rounded).monospacedDigit())
                    .foregroundStyle(alarm.enabled ? Theme.text : Theme.secondaryText)
                Text("\(AlarmMath.describe(weekdays: alarm.weekdays)) · \(alarm.caller)")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { alarm.enabled }, set: onToggle))
                .labelsHidden()
                .tint(Theme.accent)
        }
        .glassCard(padding: 16, tint: alarm.enabled ? Theme.primary : nil)
        .animation(Theme.spring, value: alarm.enabled)
    }
}

struct AlarmEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let alarm: AlarmEntry?
    let onSave: (AlarmEntry) -> Void

    @State private var time = Calendar.current.date(bySettingHour: 7, minute: 30, second: 0, of: .now)!
    @State private var weekdays: Set<Int> = []
    @State private var caller = "YNA Assistant"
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
                            .background(Circle().fill(on ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(.white.opacity(0.08))))
                            .foregroundStyle(on ? .black : Theme.text)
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
        let name = caller.trimmingCharacters(in: .whitespaces).isEmpty ? "YNA Assistant" : caller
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
