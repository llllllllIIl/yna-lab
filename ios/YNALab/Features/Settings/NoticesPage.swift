import SwiftUI

/// Which news of the chats reach the phone.
struct NoticesPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(Connection.self) private var connection
    @Environment(ClaudeInbox.self) private var inbox
    @State private var isAllowed: Bool? = true

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("Notifiche") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if isAllowed != true { AlertsCard(isAllowed: $isAllowed) }
                    if let settings = inbox.settings {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle("Avvisami quando una chat")
                            RowGroup {
                                toggle("Ha immagini da mostrarmi", .image, settings.images) { $0.images = $1 }
                                toggle("Mi fa una domanda", .question, settings.question) { $0.question = $1 }
                                toggle("Aspetta un permesso", .tap, settings.approval) { $0.approval = $1 }
                                toggle("Si ferma per un problema", .warning, settings.failed) { $0.failed = $1 }
                                toggle("Finisce, anche senza novità", .check, settings.done) { $0.done = $1 }
                            }
                        }
                        if !settings.muted.isEmpty { muted(settings.muted) }
                    } else {
                        PCStateCard()
                        if connection.isOnline { LoadingRows(rows: 5) }
                    }
                    Text("Con YNA Lab aperta, durante una chiamata o mentre ascolti il PC l'avviso arriva subito. Con l'app chiusa l'iPhone controlla ogni tanto, quindi può arrivare più tardi.")
                        .type(.note).foregroundStyle(Theme.text2)
                }
                .padding(.horizontal, Theme.margin)
                .padding(.vertical, 12)
            }
        }
        .page()
        .task(id: connection.isOnline) { await inbox.loadSettings() }
        // The permission may have been changed in the iPhone's settings.
        .task(id: scenePhase) { isAllowed = await AppModel.shared.notifications.isAllowed() }
    }

    private func toggle(_ title: String, _ glyph: Glyph, _ isOn: Bool, _ set: @escaping (inout NoticeSettings, Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { new in inbox.change { set(&$0, new) } })) {
            HStack(spacing: 12) {
                Icon(glyph).foregroundStyle(Theme.light)
                Text(title).type(.body).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
            }
        }
        .toggleStyle(.neon)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(minHeight: 52)
        .disabled(!connection.isOnline)
    }

    private func muted(_ ids: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Chat che non avvisano")
            RowGroup(inset: 14) {
                ForEach(ids, id: \.self) { id in
                    Row(inbox.chat(id)?.title ?? "Chat non più in elenco") {
                        Button { Task { await inbox.mute(id, false) } } label: { Text("Riattiva").type(.key).padding(.horizontal, 12) }
                            .buttonStyle(.key(.normal, height: 44))
                            .disabled(!connection.isOnline)
                    }
                }
            }
        }
    }
}
