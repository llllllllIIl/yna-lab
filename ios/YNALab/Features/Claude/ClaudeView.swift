import SwiftUI

struct ClaudeView: View {
    @Environment(Router.self) private var router
    @Environment(CallCenter.self) private var call
    @Environment(Connection.self) private var connection
    @Environment(ClaudeInbox.self) private var inbox

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader("Claude", status: connection.isOnline ? "\(connection.pcName ?? "Il PC") è acceso, puoi chiamare" : "Il PC non risponde",
                              light: connection.isOnline ? .on : .problem) {
                    IconKey(.bell, "Notifiche") { router.open(.notices) }
                    IconKey(.settings, "Impostazioni") { router.open(.settings(.home)) }
                }
                VStack(alignment: .leading, spacing: 14) {
                    PCStateCard()
                    Button { call.start(.pc) } label: { KeyLabel("Chiama Claude sul PC", .phone) }.buttonStyle(.key(.lit))
                    Button { call.start(.phone) } label: { KeyLabel("Chiama dal telefono", .iphone) }.buttonStyle(.key)
                    SectionTitle("Chat aperte sul PC", detail: "\(inbox.unread) da leggere", isLive: inbox.unread > 0)
                    ForEach(inbox.chats) { ChatRow(chat: $0) }
                }
                .padding(.horizontal, Theme.margin)
            }
        }
        .page()
    }
}
