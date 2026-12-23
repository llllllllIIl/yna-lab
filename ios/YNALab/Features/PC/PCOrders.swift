import SwiftUI

/// Lock, sleep, shut down. The first is harmless and acts at once.
struct PCOrders: View {
    let open: (PCView.Sheet) -> Void
    @Environment(PCModel.self) private var pc
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize >= .xxxLarge {
            VStack(spacing: 10) { keys(isWide: true) }
        } else {
            HStack(spacing: 10) { keys(isWide: false) }
        }
    }

    @ViewBuilder
    private func keys(isWide: Bool) -> some View {
        Button { Task { await pc.lock() } } label: { label("Blocca", .lock, isWide) }
            .buttonStyle(.key(.normal, height: 64, busy: pc.pending == .lock))
            .accessibilityHint("Il PC chiede la password")
        Button { open(.sleep) } label: { label("Sospendi", .moon, isWide) }
            .buttonStyle(.key(.normal, height: 64))
        Button { open(.shutdown) } label: { label("Spegni…", .power, isWide, tint: nil) }
            .buttonStyle(.key(.quietRed, height: 64))
    }

    @ViewBuilder
    private func label(_ title: String, _ glyph: Glyph, _ isWide: Bool, tint: Color? = Theme.light) -> some View {
        if isWide { KeyLabel(title, glyph) } else { StackedKeyLabel(title, glyph, tint: tint) }
    }
}

struct ShutdownSheet: View {
    @Environment(PCModel.self) private var pc
    @Environment(Connection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @State private var minutes = 15
    @State private var asksAgain = false

    private static let choices = [(5, "Tra 5 minuti"), (15, "Tra 15 minuti"), (30, "Tra 30 minuti"), (60, "Tra un'ora")]

    private var choice: String { Self.choices.first { $0.0 == minutes }?.1.lowercased() ?? "" }

    var body: some View {
        SheetPage("Spegni \(connection.pcName ?? "il PC")", text: "Salva il lavoro prima. Puoi annullare finché non si spegne.") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                ForEach(Self.choices, id: \.0) { choice in
                    Button {
                        Haptics.selection()
                        minutes = choice.0
                    } label: { Text(choice.1).type(.strong).frame(maxWidth: .infinity).padding(.horizontal, 8) }
                        .buttonStyle(.key(minutes == choice.0 ? .chosen : .normal))
                        .accessibilityAddTraits(minutes == choice.0 ? .isSelected : [])
                }
            }
            Button { order(minutes) } label: { KeyLabel("Spegni \(choice)", .power) }
                .buttonStyle(.key(.red, busy: pc.pending == .shutdown(minutes: minutes)))
            Button { asksAgain = true } label: { KeyLabel("Spegni adesso") }
                .buttonStyle(.key(.quietRed, busy: pc.pending == .shutdown(minutes: 0)))
        }
        .alert("Spegnere il PC adesso?", isPresented: $asksAgain) {
            Button("Spegni", role: .destructive) { order(0) }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("I programmi aperti si chiudono e quello che non hai salvato va perso.")
        }
    }

    private func order(_ minutes: Int) {
        Task { if await pc.shutdown(minutes: minutes) { dismiss() } }
    }
}

struct SleepSheet: View {
    @Environment(PCModel.self) private var pc
    @Environment(Connection.self) private var connection
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage("Sospendi \(connection.pcName ?? "il PC")?", text: "Per riaccenderlo dovrai toccare il PC.") {
            HStack(spacing: 10) {
                Button { dismiss() } label: { KeyLabel("Annulla") }.buttonStyle(.key)
                Button { Task { if await pc.suspend() { dismiss() } } } label: { KeyLabel("Sospendi", .moon) }
                    .buttonStyle(.key(.lit, busy: pc.pending == .sleep))
            }
        }
    }
}

/// A shutdown is on its way: there is time to change one's mind.
struct ShutdownPanel: View {
    let date: Date
    @Environment(PCModel.self) private var pc

    var body: some View {
        HStack(spacing: 14) {
            Icon(.power, size: 22).foregroundStyle(Theme.light)
            TimelineView(.periodic(from: .now, by: 5)) { _ in
                VStack(alignment: .leading, spacing: 0) {
                    Text("Il PC si spegne alle \(PCModel.clock(date))").type(.key).foregroundStyle(Theme.text)
                    Text(PCModel.wait(until: date, from: Now.date)).type(.note).foregroundStyle(Theme.text2)
                        .contentTransition(.numericText())
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 4)
            Button { Task { await pc.cancelShutdown() } } label: { Text("Annulla").type(.key).padding(.horizontal, 14) }
                .buttonStyle(.key(.normal, height: 44, busy: pc.pending == .cancelShutdown))
                .accessibilityLabel("Annulla lo spegnimento")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 8) // with the largest letters the text is taller than the key
        .frame(minHeight: 56)
        .panel(live: true)
    }
}

/// The PC's sound on the phone.
struct PCSoundPanel: View {
    let showsVolume: Bool
    @Environment(MusicModel.self) private var music

    var body: some View {
        @Bindable var music = music
        RowGroup {
            Toggle(isOn: Binding(get: { music.isListening }, set: { music.listen($0) })) {
                Row("Audio sul telefono", glyph: .phoneSound, detail: "Senti il PC da qui").frame(minHeight: 60)
            }
            .toggleStyle(.neon)
            .padding(.trailing, 14)
            if music.isListening, showsVolume {
                HStack(spacing: 14) {
                    Icon(.volumeLow, size: 22)
                    NeonSlider(value: $music.loudness, name: "Volume sul telefono")
                    Icon(.volumeHigh, size: 22)
                }
                .foregroundStyle(Theme.text2)
                .padding(.horizontal, 14)
                .frame(height: 48)
            }
        }
        .animation(Theme.Motion.panel, value: music.isListening)
    }
}
