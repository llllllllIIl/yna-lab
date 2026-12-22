import SwiftUI

struct PCView: View {
    @State private var on = true
    @State private var segment = 0
    @State private var level = 0.7

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader("PC-Casa", status: "Acceso, risponde in 12 ms", light: .on) { IconKey(.settings, "Impostazioni") {} }
                VStack(alignment: .leading, spacing: 18) {
                    Tube(shape: RoundedRectangle(cornerRadius: 14, style: .continuous), width: 3.4).frame(height: 90)
                    HStack {
                        Segments([(0, "Schermo 1"), (1, "Schermo 2")], selection: $segment)
                        Button {} label: { KeyLabel("Usa il PC", .expand) }.buttonStyle(.key(.lit, height: 44))
                    }
                    HStack(spacing: 14) {
                        gauge(0.34, "CPU")
                        gauge(0.66, "RAM")
                        gauge(nil, "GPU")
                    }
                    HStack(spacing: 10) {
                        Button {} label: { StackedKeyLabel("Blocca", .lock) }.buttonStyle(.key(.normal, height: 64))
                        Button {} label: { StackedKeyLabel("Sospendi", .moon) }.buttonStyle(.key(.chosen, height: 64))
                        Button {} label: { StackedKeyLabel("Spegni…", .power, tint: nil) }.buttonStyle(.key(.quietRed, height: 64))
                    }
                    RowGroup {
                        Toggle(isOn: $on) { Row("Audio sul telefono", glyph: .phoneSound, detail: "Senti il PC da qui") }.padding(.trailing, 14)
                        NeonSlider(value: $level, name: "Volume").padding(.horizontal, 14)
                        Row("Equalizzatore", glyph: .equalizer) { RowArrow(value: "Mio") }
                    }
                    .toggleStyle(.neon)
                    Ruler(value: 0.41).frame(height: 26)
                    HStack(spacing: 26) {
                        TubeText(text: "ELIMINA", height: 30, tone: .red, spacing: 24)
                        TubeText(text: "TIENI", height: 30, spacing: 24)
                    }
                    TubeText(text: "07:30", height: 90).frame(maxWidth: .infinity)
                    Button {} label: { KeyLabel("Elimina 11 elementi", .trash) }.buttonStyle(.key(.red))
                    Button {} label: { KeyLabel("Consenti") }.buttonStyle(.key(.lit, busy: true))
                    Button {} label: { KeyLabel("Collega") }.buttonStyle(.key).disabled(true)
                    HStack(spacing: 12) {
                        AttentionMark(tone: .violet).frame(height: 40)
                        SearchingRuler().frame(width: 80, height: 18)
                        Tag("842 MB")
                        Tag("Tieni", .check, isLit: true)
                    }
                    RunningLight()
                    LoadingRows()
                    TextField(text: .constant(""), prompt: .prompt("Scrivi un'altra risposta")) {}.fieldFrame(focused: true)
                    EmptyNote(glyph: .chats, title: "Nessuna chat aperta", text: "Apri Claude sul PC oppure inizia da qui.", key: "Nuova chat")
                }
                .padding(.horizontal, Theme.margin)
            }
        }
        .page()
    }

    private func gauge(_ value: Double?, _ name: String) -> some View {
        ArcRuler(value: value, from: -132, to: 132, ticks: 44).frame(width: 104, height: 104)
            .overlay { Text(value.map { "\(Int($0 * 100))%" } ?? "–").type(.numeral(31)).foregroundStyle(Theme.text) }
            .overlay(alignment: .bottom) { Text(name).type(.note).foregroundStyle(Theme.text2) }
    }
}

struct RemoteScreenView: View {
    let screen: Int
    var body: some View { Color.black.ignoresSafeArea() }
}
