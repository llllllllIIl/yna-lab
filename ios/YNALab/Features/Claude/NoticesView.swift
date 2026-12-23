import SwiftUI

/// What the chats wanted to tell: pictures to see, questions, permissions. New ones first.
struct NoticesView: View {
    @Environment(Router.self) private var router
    @Environment(Connection.self) private var connection
    @Environment(ClaudeInbox.self) private var inbox
    @State private var answering: ChatNotice?
    @State private var isAllowed: Bool? = true

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("Notifiche", subtitle: inbox.unread > 0 ? "\(inbox.unread) da leggere" : "Tutto letto", back: { router.claude = [] }) {
                IconKey(.settings, "Quali notifiche ricevere") { router.open(.settings(.notices)) }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    PCStateCard().padding(.bottom, 12)
                    if isAllowed == nil || isAllowed == false { AlertsCard(isAllowed: $isAllowed).padding(.bottom, 14) }
                    let new = inbox.notices.filter { !$0.read }, old = inbox.notices.filter(\.read)
                    if !new.isEmpty {
                        HStack {
                            SectionTitle("Da vedere")
                            Button { withAnimation(Theme.Motion.list) { inbox.markAllRead() } } label: {
                                Text("Segna tutte come lette").type(.key).foregroundStyle(Theme.light).frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(new) { row($0) }
                    }
                    if !old.isEmpty {
                        SectionTitle(new.isEmpty ? "Già viste" : "Prima").padding(.top, new.isEmpty ? 0 : 20)
                        ForEach(old) { row($0) }
                    }
                    if inbox.notices.isEmpty, connection.isOnline {
                        EmptyNote(glyph: .bell, title: "Nessuna novità", text: "Quando una chat ha immagini da mostrarti o ti chiede qualcosa, la trovi qui.").padding(.top, 60)
                    }
                }
                .padding(.horizontal, Theme.margin)
                .padding(.vertical, 12)
                .animation(Theme.Motion.list, value: inbox.notices)
            }
            .refreshable { await inbox.refresh() }
        }
        .page()
        .sheet(item: $answering) { AnswerSheet(notice: $0) }
        .task {
            isAllowed = await AppModel.shared.notifications.isAllowed()
            await inbox.refresh()
            if LaunchOptions.step == "answer" { answering = inbox.notices.first }
        }
    }

    private func row(_ notice: ChatNotice) -> some View {
        NoticeRow(notice: notice, canAnswer: canAnswer(notice)) { answering = notice }
    }

    private func canAnswer(_ notice: ChatNotice) -> Bool {
        !notice.read && notice.kind != .approval && connection.isOnline && inbox.chat(notice.chat.id).map { $0.reply.first != .screen } ?? false
    }
}

private struct NoticeRow: View {
    let notice: ChatNotice
    let canAnswer: Bool
    let answer: () -> Void
    @Environment(Router.self) private var router
    @Environment(ClaudeInbox.self) private var inbox

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                inbox.markNoticesRead([notice.id])
                router.claude.append(.chat(notice.chat.id))
            } label: {
                HStack(alignment: .top, spacing: 15) {
                    Icon(notice.kind.glyph, size: 23).foregroundStyle(tint).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 8) {
                            Text(notice.chat.title).type(.strong).foregroundStyle(Theme.text).lineLimit(1)
                            if !notice.read { Lamp() }
                            Spacer(minLength: 8)
                            Text(ChatWords.short(notice.at, now: Now.date)).type(.note).foregroundStyle(Theme.text2).fixedSize()
                        }
                        Text(notice.kind == .question ? "«\(notice.text)»" : notice.text).type(.secondary)
                            .foregroundStyle(notice.read ? Theme.text2 : notice.kind == .images ? Theme.light : Theme.text).lineLimit(3)
                            .multilineTextAlignment(.leading)
                        if !notice.images.isEmpty, !notice.read { pictures.padding(.top, 10) }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityValue(notice.read ? "" : "da leggere")
            if canAnswer {
                Button(action: answer) { Text("Rispondi").type(.key).padding(.horizontal, 16) }
                    .buttonStyle(.key(.normal, height: 44))
                    .padding(.top, 12)
                    .padding(.leading, ChatRow.inset)
                    .accessibilityLabel("Rispondi a \(notice.chat.title)")
            }
        }
        .padding(.vertical, 13)
        .overlay(alignment: .bottom) { ChatRowLine(isWorking: false) }
    }

    private var tint: Color {
        if notice.read { return Theme.text3 }
        return switch notice.kind {
        case .question, .approval: Theme.violetText
        case .failed: Theme.redText
        case .images, .done: Theme.light
        }
    }

    private var pictures: some View {
        HStack(spacing: 8) {
            ForEach(notice.images.prefix(3)) { image in
                let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                Color.clear.aspectRatio(111 / 72, contentMode: .fit)
                    .overlay { ChatPicture(chat: notice.chat.id, image: image.id, width: 480) }
                    .overlay {
                        if notice.images.count > 3, image == notice.images[2] {
                            ZStack {
                                Theme.night.opacity(0.62)
                                Text("+\(notice.images.count - 3)").type(.heading).foregroundStyle(.white)
                            }
                        }
                    }
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(Theme.liveEdge, lineWidth: 1) }
            }
        }
    }
}

/// A quick answer without opening the chat.
private struct AnswerSheet: View {
    let notice: ChatNotice
    @Environment(ClaudeInbox.self) private var inbox
    @Environment(Banners.self) private var banners
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var talk = inbox.talk(notice.chat.id)
        let isEmpty = talk.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        SheetPage("Rispondi a \(notice.chat.title)", text: notice.kind == .question ? "«\(notice.text)»" : notice.text) {
            HStack(alignment: .bottom, spacing: 6) {
                TextField(text: $talk.draft, prompt: .prompt("Scrivi a Claude"), axis: .vertical) { Text("Risposta") }
                    .lineLimit(1...5)
                    .focused($isFocused)
                    .padding(.vertical, 13)
                DictationKey($talk.draft).padding(.bottom, 3)
            }
            .padding(.trailing, -11)
            .fieldFrame(focused: isFocused)
            if talk.way == .note { Text(talk.way.meaning).type(.note).foregroundStyle(Theme.text2) }
            Button {
                let text = talk.draft
                dismiss()
                Task {
                    if await talk.sendNow(text) {
                        inbox.markRead(notice.chat.id)
                        banners.show("Risposta inviata", "Claude riprende a lavorare")
                    } else {
                        banners.problem("Non è partita", "L'ho tenuta nella chat per te.")
                    }
                }
            } label: { KeyLabel("Invia", .send) }
            .buttonStyle(.key(.lit))
            .disabled(isEmpty || talk.draft.count > OutgoingReply.limit(talk.way))
        }
        .onAppear { isFocused = true }
    }
}

/// The iPhone is not allowed to tell: why it is worth it, and the key.
struct AlertsCard: View {
    @Binding var isAllowed: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Icon(.bell).foregroundStyle(Theme.light)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ti avviso anche fuori dall'app?").type(.strong).foregroundStyle(Theme.text)
                    Text("Solo quando una chat ha qualcosa da mostrarti o ti chiede qualcosa.").type(.secondary).foregroundStyle(Theme.text2)
                }
            }
            Button {
                if isAllowed == false { PhoneSettings.openNotifications() } else {
                    Task { isAllowed = await AppModel.shared.notifications.askPermission() }
                }
            } label: { KeyLabel(isAllowed == false ? "Apri Impostazioni" : "Consenti le notifiche") }
            .buttonStyle(.key)
        }
        .padding(14)
        .panel()
    }
}
