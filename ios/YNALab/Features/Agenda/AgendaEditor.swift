import SwiftData
import SwiftUI

struct AgendaEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let item: AgendaItem?
    let day: Date

    @State private var title = ""
    @State private var start = Date.now
    @State private var end = Date.now.addingTimeInterval(3600)
    @State private var priority = false
    @State private var notes = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Titolo", text: $title)
                DatePicker("Inizio", selection: $start)
                DatePicker("Fine", selection: $end, in: start...)
                Toggle("Priorità alta", isOn: $priority).tint(Theme.accent)
                TextField("Note", text: $notes, axis: .vertical).lineLimit(3...6)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(item == nil ? "Nuovo impegno" : "Modifica")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") { save() }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear(perform: load)
    }

    private func load() {
        if let item {
            title = item.title; start = item.start; end = item.end; priority = item.priority; notes = item.notes
        } else {
            let cal = Calendar.current
            let hour = cal.component(.hour, from: .now) + 1
            start = cal.date(bySettingHour: min(hour, 23), minute: 0, second: 0, of: day) ?? day
            end = start.addingTimeInterval(3600)
        }
    }

    private func save() {
        let clean = title.trimmingCharacters(in: .whitespaces)
        if let item {
            item.title = clean; item.start = start; item.end = max(end, start); item.priority = priority; item.notes = notes
        } else {
            context.insert(AgendaItem(title: clean, start: start, end: max(end, start), priority: priority, notes: notes))
        }
        Theme.tap()
        dismiss()
    }
}
