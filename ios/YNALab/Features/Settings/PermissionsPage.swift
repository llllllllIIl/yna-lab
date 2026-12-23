import SwiftUI

/// What the app can do on the phone, what each thing is for, and how to change it.
struct PermissionsPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(Connection.self) private var connection
    @State private var states: [Permission: Permission.State] = [:]

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("Permessi") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    RowGroup(inset: 50) {
                        ForEach(Permission.allCases) { permission in
                            if let state = states[permission] { row(permission, state) }
                        }
                        if connection.localNetworkDenied {
                            row("Rete locale", "Per trovare il PC in casa. iOS non dice all'app se è attiva: di solito manca quando il PC non risponde.", .wifi, .refused) {}
                        }
                    }
                    Text("iOS chiede ogni permesso una volta sola, quando serve. Dopo si cambia nelle impostazioni dell'iPhone, alla voce YNA Lab.")
                        .type(.note).foregroundStyle(Theme.text2)
                    Button { PhoneSettings.open() } label: { KeyLabel("Apri le impostazioni di YNA Lab") }.buttonStyle(.key(.normal))
                }
                .padding(.horizontal, Theme.margin)
                .padding(.vertical, 12)
            }
        }
        .page()
        .task(id: scenePhase) { await read() }
    }

    private func read() async {
        for permission in Permission.allCases { states[permission] = await permission.state() }
    }

    private func row(_ permission: Permission, _ state: Permission.State) -> some View {
        row(permission.name, permission.purpose, permission.glyph, state) {
            Task {
                await permission.ask()
                await read()
            }
        }
    }

    private func row(_ name: String, _ purpose: String, _ glyph: Glyph, _ state: Permission.State, ask: @escaping () -> Void) -> some View {
        Row(name, glyph: glyph, detail: purpose, tint: state == .refused ? Theme.redText : Theme.light) {
            switch state {
            case .given:
                Icon(.check, size: 20).foregroundStyle(Theme.light).accessibilityHidden(false).accessibilityLabel("Attivo")
            case .neverAsked:
                Button(action: ask) { Text("Consenti").type(.key).padding(.horizontal, 12) }.buttonStyle(.key(.lit, height: 44))
                    .accessibilityLabel("Consenti \(name)")
            case .partial, .refused:
                Button { PhoneSettings.open() } label: { Text(state == .partial ? "Solo alcune" : "Spento").type(.key).padding(.horizontal, 12) }
                    .buttonStyle(.key(state == .partial ? .normal : .quietRed, height: 44))
                    .accessibilityLabel("\(name), \(state == .partial ? "solo alcune" : "spento"), apri impostazioni")
            }
        }
    }
}
