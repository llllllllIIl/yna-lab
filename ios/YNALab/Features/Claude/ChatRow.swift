import SwiftUI

/// One of Claude's chats on the PC, in the list of the Claude tab and in the one of a call.
struct ChatRow: View {
    let chat: PCChat

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(chat.title).type(.strong).foregroundStyle(Theme.text)
            Text(chat.activity ?? chat.lastClaude ?? "").type(.secondary).foregroundStyle(Theme.text2).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}
