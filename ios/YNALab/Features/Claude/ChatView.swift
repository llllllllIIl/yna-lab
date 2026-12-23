import SwiftUI

/// One of Claude's chats: what was said, the pictures, the question waiting for the user, and the answer.
struct ChatView: View {
    let id: String
    @Environment(Router.self) private var router
    @Environment(Connection.self) private var connection
    @Environment(ClaudeInbox.self) private var inbox

    var body: some View { OpenChat(talk: inbox.talk(id)) }
}

private struct OpenChat: View {
    @Bindable var talk: ChatTalk
    @Environment(Router.self) private var router
    @Environment(Connection.self) private var connection
    @Environment(CallCenter.self) private var call
    @Environment(ClaudeInbox.self) private var inbox
    @Environment(\.isInFront) private var isInFront
    @Environment(\.scenePhase) private var scenePhase
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var isAtEnd = true
    @State private var hasNew = false
    @State private var picture: String?
    @State private var answer: ChatAnswer?
    @State private var link: AskedLink?

    private struct AskedLink: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline().overlay { if isWorking { RunningLight() } }
            messages
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if talk.hasLoaded { ReplyBar(talk: talk, open: openOnPC) } }
        .page()
        .environment(\.openURL, OpenURLAction { url in
            link = AskedLink(url: url)
            return .handled
        })
        .sheet(item: $link) { asked in LinkSheet(url: asked.url) }
        .onAppear { talk.isWatched = true }
        .onDisappear { talk.isWatched = false }
        .onChange(of: isSeen, initial: true) { _, isSeen in if isSeen { inbox.markRead(talk.id) } }
        .onChange(of: talk.chat?.unread) { _, isUnread in if isSeen, isUnread ?? false { inbox.markRead(talk.id) } }
        .onChange(of: talk.chat?.question, initial: true) { _, question in
            if answer?.question != question { answer = question.map(ChatAnswer.init) }
        }
        .onChange(of: connection.isOnline) { _, isOnline in if isOnline { Task { await talk.load() } } }
        .task(id: isWorking && isSeen) {
            // The words of a long job are not told one by one.
            while isWorking, isSeen, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { await talk.load() }
            }
        }
    }

    private var chat: PCChat? { talk.chat }
    private var isWorking: Bool { chat?.state == .working && connection.isOnline }
    private var isSeen: Bool { isInFront && scenePhase == .active }

    // MARK: Top

    private var header: some View {
        TimelineView(.periodic(from: .now, by: 20)) { _ in
            PageHeader(chat?.title ?? "Chat", subtitle: subtitle, subtitleColor: chat?.state.needsUser ?? false ? Theme.violetText : Theme.text2, back: back) {
                IconKey(.phone, "Chiama Claude su questa chat") { call.start(.pc, chat: talk.id) }.disabled(!connection.isOnline)
            }
        }
    }

    private var subtitle: String? {
        guard connection.isOnline else { return "Il PC non risponde" }
        return chat.map { ChatWords.header($0, now: Now.date) }
    }

    private func back() { if !router.claude.isEmpty { router.claude.removeLast() } }

    // MARK: Messages

    @ViewBuilder private var messages: some View {
        if talk.hasLoaded {
            conversation
        } else if !connection.isOnline {
            ScrollView { PCStateCard().padding(Theme.margin) }
        } else if let problem = talk.problem {
            VStack {
                Spacer()
                EmptyNote(glyph: .warning, title: "Non riesco a leggere la chat", text: problem, key: "Riprova") { Task { await talk.load() } }
                Spacer()
            }
        } else {
            LoadingRows(rows: 4).padding(Theme.margin).frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var conversation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if talk.log.more { SearchingRuler().frame(width: 74, height: 18).frame(maxWidth: .infinity).opacity(talk.isLoadingOlder ? 1 : 0) }
                let all = talk.log.messages
                ForEach(Array(all.enumerated()), id: \.element.id) { place, message in
                    if place == 0 ? !talk.log.more : !Calendar.current.isDate(message.at, inSameDayAs: all[place - 1].at) {
                        Text(ChatWords.heading(message.at, now: Now.date)).type(.note).foregroundStyle(Theme.text3).frame(maxWidth: .infinity)
                    }
                    MessageView(chat: talk.id, message: message, picture: $picture, pick: canPick(message) ? pick : nil)
                }
                if isWorking, talk.outgoing.isEmpty { WorkingLine(activity: chat?.activity) }
                ForEach(talk.outgoing) { reply in
                    OutgoingBubble(reply: reply) { talk.sendAgain(reply.id) } discard: {
                        if talk.draft.isEmpty { talk.draft = reply.text }
                        talk.discard(reply.id)
                    } openCopy: { copy in
                        talk.discard(reply.id)
                        router.claude = [.chat(copy)]
                    }
                }
                waiting
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 14)
            .padding(.bottom, 16)
            .animation(Theme.Motion.card, value: talk.outgoing)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        // Older messages come above and push nothing; at the end the page follows what is new.
        .defaultScrollAnchor(isAtEnd || talk.isLoadingOlder ? .bottom : .top, for: .sizeChanges)
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY >= $0.contentSize.height - 40 } action: { _, isEnd in
            isAtEnd = isEnd
            if isEnd { hasNew = false }
        }
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.minY < 240 } action: { _, isTop in
            if isTop { Task { await talk.loadOlder() } }
        }
        .onChange(of: talk.log.messages.last?.id) { if !isAtEnd { hasNew = true } }
        .overlay(alignment: .bottom) {
            if hasNew {
                Button {
                    withAnimation(Theme.Motion.panel) { position.scrollTo(edge: .bottom) }
                } label: {
                    HStack(spacing: 7) {
                        Icon(.arrowDown, size: 17)
                        Text("Nuovi messaggi").type(.key)
                    }
                    .padding(.horizontal, 14)
                }
                .buttonStyle(.key(.chosen, height: 44))
                .padding(.bottom, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Theme.Motion.panel, value: hasNew)
    }

    // MARK: What waits for the user

    @ViewBuilder private var waiting: some View {
        if talk.outgoing.isEmpty, let chat {
            switch chat.state {
            case .asks:
                if let answer {
                    QuestionView(chat: talk.id, answer: Binding(get: { answer }, set: { self.answer = $0 }), images: lastImages, picture: $picture, way: talk.way) {
                        if talk.way == .screen { openOnPC() } else { talk.send(answer.text) }
                    }
                }
            case .needsApproval: PermissionView(text: permission, open: openOnPC)
            case .working, .done, .closed: EmptyView()
            }
        }
    }

    private var lastImages: [ChatImage] { talk.log.messages.last { $0.role == .claude }?.images ?? [] }

    /// What Claude wants to do is told by its notice.
    private var permission: String {
        inbox.notices.first { $0.chat.id == talk.id && $0.kind == .approval }?.text ?? "Vuole fare qualcosa e chiede prima a te."
    }

    /// Two or more pictures and no ready answers: probably a comparison.
    private func canPick(_ message: ChatMessage) -> Bool {
        message.id == talk.log.messages.last?.id && message.images.count > 1 && chat?.state != .asks && chat?.state != .working
            && talk.outgoing.isEmpty && talk.way != .screen
    }

    private func pick(_ image: ChatImage) {
        let place = (lastImages.firstIndex(of: image) ?? 0) + 1
        talk.draft = image.caption.map { "Scelgo «\($0)»." } ?? "Scelgo l'immagine \(place)."
        Haptics.selection()
    }

    /// Brings the chat to the front on the PC and goes there with the remote screen.
    private func openOnPC() {
        Task {
            do {
                try await connection.client.openOnPC(chat: talk.id)
                router.cover = .screen(0)
            } catch {
                connection.report(error)
                inbox.tell(error)
            }
        }
    }
}

/// Claude is at work: on what.
private struct WorkingLine: View {
    let activity: String?

    var body: some View {
        HStack(spacing: 11) {
            Icon(.claude, size: 21).foregroundStyle(Theme.light)
            Text(activity ?? "Ci sta lavorando").type(.secondary).foregroundStyle(Theme.text2)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A link in a chat was written by somebody else: say where it goes before opening it.
private struct LinkSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage("Apro questa pagina?", text: "Il collegamento viene dalla chat e si apre in Safari.") {
            Text(url.absoluteString).type(.note).foregroundStyle(Theme.text).lineLimit(5).textSelection(.enabled)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).panel()
            HStack(spacing: 10) {
                Button { dismiss() } label: { KeyLabel("Annulla") }.buttonStyle(.key)
                Button {
                    UIApplication.shared.open(url)
                    dismiss()
                } label: { KeyLabel("Apri") }.buttonStyle(.key(.lit))
            }
        }
    }
}
