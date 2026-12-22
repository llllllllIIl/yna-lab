import SwiftUI

struct PCView: View {
    @State private var on = true
    @State private var segment = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SectionHeader("PC") { IconKey(.expand, "Schermo intero") {} }
                Group {
                    HStack(alignment: .bottom) {
                        ArcRuler(value: 0.42, from: -140, to: 30, ticks: 32).frame(width: 84, height: 84)
                        ArcRuler(value: 0.14, from: -135, to: 135, ticks: 54).frame(width: 150, height: 150)
                            .overlay { Text("14").type(.numeral(58)).foregroundStyle(Theme.text) }
                        ArcRuler(value: 0.08, from: 140, to: -30, ticks: 32).frame(width: 84, height: 84)
                    }
                    .frame(maxWidth: .infinity)
                    Ruler(value: 0.6, ticks: 74).frame(height: 24)
                    HStack {
                        Button {} label: { KeyLabel("Blocca", .lock) }.buttonStyle(.key)
                        Button {} label: { KeyLabel("Apri", .expand) }.buttonStyle(.key(.lit))
                    }
                    HStack {
                        Button {} label: { KeyLabel("Spegni…", .power) }.buttonStyle(.key(.quietRed))
                        Button {} label: { KeyLabel("Elimina", .trash) }.buttonStyle(.key(.red))
                    }
                    Button {} label: { KeyLabel("Non disponibile", .moon) }.buttonStyle(.key).disabled(true)
                    Segments([(0, "Schermo 1"), (1, "Schermo 2"), (2, "Tutti")], selection: $segment)
                    RowGroup(live: true) {
                        Toggle(isOn: $on) { Row("Audio sul telefono", glyph: .phoneSound) }
                        Toggle(isOn: .constant(false)) { Row("Silenzia pubblicità", glyph: .mute) }
                        Row("Equalizzatore", glyph: .equalizer, detail: "Solo sul telefono") { RowArrow(value: "Mio") }
                    }
                    .toggleStyle(.neon)
                    .padding(.trailing, 0)
                    HStack(spacing: 26) {
                        TubeText(text: "ELIMINA", height: 26, tone: .red)
                        TubeText(text: "TIENI", height: 26)
                        TubeText(text: "TIENI", height: 26, light: 0)
                    }
                    TubeText(text: "07:30", height: 84).frame(maxWidth: .infinity)
                    HStack(spacing: 12) {
                        AttentionMark().frame(height: 40)
                        AttentionMark(tone: .violet).frame(height: 40)
                        SearchingRuler().frame(width: 80, height: 18)
                        Tag("Versione 2")
                    }
                    TextField(text: .constant(""), prompt: .prompt("Rispondi a Claude")) {}.fieldFrame(focused: true)
                    EmptyNote(glyph: .chats, title: "Nessuna chat aperta", text: "Le chat di Claude aperte sul PC compaiono qui.", key: "Aggiorna")
                }
                .padding(.horizontal, Theme.margin)
            }
        }
        .page()
    }
}

struct RemoteScreenView: View {
    let screen: Int
    var body: some View { Color.black.ignoresSafeArea() }
}
