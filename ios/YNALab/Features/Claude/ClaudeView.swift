import SwiftUI

struct ClaudeView: View {
    @Environment(Router.self) private var router
    @Environment(CallCenter.self) private var call
    @Environment(Connection.self) private var connection
    @Environment(ClaudeInbox.self) private var inbox

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SectionHeader("Claude") {
                    IconKey(.bell, "Notifiche") { router.open(.notices) }
                    IconKey(.settings, "Impostazioni") { router.open(.settings(.home)) }
                }
                Group {
                    HStack(spacing: 9) {
                        Lamp(isOn: connection.isOnline)
                        Text(connection.pcName ?? "PC").type(.secondary).foregroundStyle(Theme.text2)
                        Spacer()
                        if let ms = connection.latencyMs { Text("\(ms) ms").type(.secondary).foregroundStyle(Theme.text3) }
                    }
                    PCStateCard()
                    Button { call.start(.pc) } label: { KeyLabel("Chiama Claude sul PC", .phone) }.buttonStyle(.key(.lit))
                    Button { call.start(.phone) } label: { KeyLabel("Chiama dal telefono", .iphone) }.buttonStyle(.key)
                    SectionTitle("Chat aperte sul PC", detail: "\(inbox.unread) da leggere", isLive: inbox.unread > 0)
                    RowGroup(inset: 14) {
                        ForEach(inbox.chats) { chat in
                            Row(chat.title, detail: chat.activity ?? chat.lastClaude) { RowArrow() }
                        }
                    }
                }
                .padding(.horizontal, Theme.margin)
            }
        }
        .page()
    }
}
