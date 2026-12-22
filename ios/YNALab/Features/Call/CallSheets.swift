import SwiftUI
import UIKit

/// Claude's chats on the PC, during a call: touch one and Claude reads it.
struct CallChatsSheet: View {
    @Environment(CallCenter.self) private var call
    @Environment(ClaudeInbox.self) private var inbox
    @Environment(Connection.self) private var connection
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTop("Chat sul PC", text: inbox.chats.isEmpty ? nil : "Tocca una chat e Claude la legge.")
            ScrollView {
                if inbox.chats.isEmpty {
                    if connection.isOnline {
                        EmptyNote(glyph: .chats, title: "Nessuna chat aperta", text: "Apri Claude sul PC e la trovi qui.")
                    } else {
                        PCStateCard().padding(16)
                    }
                }
                LazyVStack(spacing: 0) {
                    ForEach(inbox.chats) { chat in
                        if chat.id != inbox.chats.first?.id { Hairline().padding(.horizontal, 16) }
                        row(chat)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .presentationDetents([.medium, .large])
        .presentationBackground { SheetBackground() }
        .presentationCornerRadius(Theme.Radius.sheet)
        .presentationDragIndicator(.hidden)
    }

    private func row(_ chat: PCChat) -> some View {
        HStack(spacing: 4) {
            Button {
                call.read(chat: chat.id)
                dismiss()
            } label: {
                ChatRow(chat: chat).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Claude la legge")
            Button {
                dismiss()
                router.open(.chat(chat.id))
                call.isExpanded = false
            } label: {
                HStack(spacing: 2) {
                    Text("Apri").type(.key)
                    Icon(.next, size: 14)
                }
                .foregroundStyle(Theme.light)
                .padding(.horizontal, 8)
                .frame(minWidth: 44, minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Apri \(chat.title)")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
    }
}

/// Everything that was said, oldest first.
struct ConversationSheet: View {
    let lines: [CallScene.Line]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTop("Conversazione") {
                Button {
                    UIPasteboard.general.string = lines.map { ($0.isUser ? "Tu: " : "Claude: ") + $0.text }.joined(separator: "\n")
                    Haptics.success()
                } label: {
                    HStack(spacing: 7) {
                        Icon(.copy, size: 19)
                        Text("Copia").type(.key)
                    }
                    .padding(.horizontal, 12)
                }
                .buttonStyle(.key(.normal, height: 44))
            }
            ScrollView {
                VStack(spacing: 14) { ForEach(lines, content: bubble) }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .textSelection(.enabled)
            }
            .defaultScrollAnchor(.bottom)
            .scrollBounceBehavior(.basedOnSize)
        }
        .presentationDetents([.medium, .large])
        .presentationBackground { SheetBackground() }
        .presentationCornerRadius(Theme.Radius.sheet)
        .presentationDragIndicator(.hidden)
    }

    @ViewBuilder private func bubble(_ line: CallScene.Line) -> some View {
        if line.isUser {
            Text(line.text).type(.body).foregroundStyle(Theme.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background { RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous).fill(Theme.chosen) }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
                .accessibilityLabel("Tu: \(line.text)")
        } else {
            Text(line.text).type(.body).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 32)
                .accessibilityLabel("Claude: \(line.text)")
        }
    }
}

/// Grabber, title and an optional key of a sheet whose content scrolls.
private struct SheetTop<Trailing: View>: View {
    let title: String
    var text: String?
    @ViewBuilder let trailing: Trailing

    init(_ title: String, text: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.text = text
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x3A5FA5)).frame(width: 36, height: 4)
                .accessibilityHidden(true)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).type(.subheading).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                    if let text { Text(text).type(.secondary).foregroundStyle(Theme.text2) }
                }
                Spacer(minLength: 0)
                trailing
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }
}

private extension SheetTop where Trailing == EmptyView {
    init(_ title: String, text: String? = nil) { self.init(title, text: text) { EmptyView() } }
}
