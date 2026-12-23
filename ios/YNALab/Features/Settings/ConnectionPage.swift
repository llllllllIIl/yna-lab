import SwiftUI

/// The PC, the ways to reach it, and the end of the pairing.
struct ConnectionPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(Connection.self) private var connection
    @Environment(Router.self) private var router
    @State private var isAdding = false
    @State private var asksToLeave = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("PC") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if connection.isOnline { here } else { PCStateCard() }
                    if connection.isPaired {
                        addresses
                        outside
                        VStack(spacing: 10) {
                            Button { router.open(.pairing) } label: { KeyLabel("Collega un altro PC", .qr) }.buttonStyle(.key(.normal))
                            Button { asksToLeave = true } label: { KeyLabel("Scollega questo telefono") }.buttonStyle(.key(.quietRed))
                        }
                    }
                }
                .padding(.horizontal, Theme.margin)
                .padding(.vertical, 12)
            }
        }
        .page()
        .sheet(isPresented: $isAdding) { AddressSheet() }
        .alert("Scollegare questo telefono da \(connection.pcName ?? "questo PC")?", isPresented: $asksToLeave) {
            Button("Scollega", role: .destructive) {
                router.settings = nil
                connection.forget()
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Agenda, sveglie e foto restano. Per usare di nuovo il PC dovrai inquadrare il codice.")
        }
        .task { if LaunchOptions.step == "address" { isAdding = true } }
    }

    private var here: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Icon(.pc, size: 30).foregroundStyle(Theme.light)
                VStack(alignment: .leading, spacing: 2) {
                    Text(connection.pcName ?? "PC").type(.subheading).foregroundStyle(Theme.text)
                    HStack(spacing: 8) {
                        Lamp()
                        Text(speed).type(.secondary).foregroundStyle(Theme.text2).contentTransition(.numericText())
                    }
                }
                Spacer(minLength: 0)
            }
            if let version = connection.pcVersion {
                Hairline()
                Text("Programma sul PC, versione \(version.prefix { $0 != "+" })").type(.note).foregroundStyle(Theme.text2)
            }
        }
        .padding(16)
        .panel(live: true)
        .accessibilityElement(children: .combine)
    }

    private var speed: String {
        let place = connection.current.map { $0.kind == .manual ? "indirizzo scritto a mano" : $0.kind == .tailscale ? "con Tailscale" : $0.kind == .hotspot ? "dall'hotspot" : "nella rete di casa" }
        return [connection.latencyMs.map { "Risponde in \($0) ms" } ?? "Collegato", place].compactMap(\.self).joined(separator: ", ")
    }

    private var addresses: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Indirizzi", detail: "Sceglie da solo il più veloce")
            RowGroup(inset: 14) {
                ForEach(PCAddress.ranked(connection.addresses), id: \.address) { item in
                    let isUsed = connection.isOnline && item.address == connection.current?.address
                    Row(item.address.host, detail: item.kind.label + (isUsed ? ", in uso" : "")) {
                        if isUsed { Lamp() } else if connection.addresses.count > 1 {
                            IconKey(.close, "Togli \(item.address.host)") { withAnimation(Theme.Motion.list) { connection.removeAddress(item) } }
                        }
                    }
                }
                Button { isAdding = true } label: { Row("Aggiungi un indirizzo", glyph: .plus) }.buttonStyle(.plain)
            }
        }
    }

    private var hasTailscale: Bool { connection.addresses.contains { $0.kind == .tailscale } }

    private var outside: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Fuori casa", detail: hasTailscale ? "Pronto" : nil, isLive: hasTailscale)
            Text(hasTailscale
                 ? "Con Tailscale acceso sull'iPhone il PC risponde ovunque tu sia. Se fuori casa non risponde, apri Tailscale e controlla che sia attivo."
                 : "Per usare il PC anche fuori installa Tailscale, gratis, sul PC e sull'iPhone, ed entra con lo stesso account. Poi l'app lo trova da sola.")
                .type(.secondary).foregroundStyle(Theme.text2)
            Button {
                if let url = URL(string: "https://apps.apple.com/app/tailscale/id1470499037") { openURL(url) }
            } label: { KeyLabel("Tailscale su App Store", .link) }
            .buttonStyle(.key(.normal, height: 44))
        }
    }
}

private struct AddressSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Connection.self) private var connection
    @State private var text = ""
    @State private var isWrong = false
    @FocusState private var isFocused: Bool

    var body: some View {
        SheetPage("Aggiungi un indirizzo", text: "L'indirizzo del PC in un'altra rete, oppure il suo nome.") {
            TextField("Indirizzo", text: $text, prompt: .prompt("192.168.1.20"))
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($isFocused)
                .onSubmit(add)
                .fieldFrame(focused: isFocused, error: isWrong, height: 52)
                .accessibilityIdentifier("new-address")
            if isWrong { Text("Questo indirizzo non è scritto bene.").type(.note).foregroundStyle(Theme.redText) }
            Button(action: add) { KeyLabel("Aggiungi") }.buttonStyle(.key(.lit)).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onChange(of: text) { isWrong = false }
        .onAppear { isFocused = true }
    }

    private func add() {
        guard let address = HostAddress.parse(text) else { return isWrong = true }
        connection.addAddress(address)
        dismiss()
    }
}
