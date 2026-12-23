import SwiftUI

/// The first section: calling Claude, and Claude's chats of the PC.
struct ClaudeView: View {
    @Environment(Router.self) private var router
    @Environment(\.isInFront) private var isInFront

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.claude) {
            ClaudeHome()
                .environment(\.isInFront, isInFront && router.claude.isEmpty)
                .navigationDestination(for: Router.ClaudePage.self) { page in
                    switch page {
                    case .chat(let id): ChatView(id: id).id(id)
                    case .notices: NoticesView()
                    }
                }
        }
    }
}

private struct ClaudeHome: View {
    @Environment(Router.self) private var router
    @Environment(Connection.self) private var connection
    @Environment(ClaudeInbox.self) private var inbox
    @State private var isSearching = false

    var body: some View {
        ZStack {
            if isSearching {
                ChatSearch { withAnimation(.easeOut(duration: 0.18)) { isSearching = false } }.transition(.opacity)
            } else {
                list.transition(.opacity)
            }
        }
        .page()
        .onAppear { if LaunchOptions.step?.hasPrefix("search") ?? false { isSearching = true } }
        .onChange(of: router.topRequests) { if router.tab == .claude { isSearching = false } }
    }

    private var list: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SectionHeader("Claude", status: status, light: connection.isOnline ? .on : isLost ? .problem : .none) {
                        IconKey(.bell, "Notifiche") { router.claude = [.notices] }
                            .overlay(alignment: .topTrailing) { if inbox.unread > 0 { Lamp().padding(7) } }
                            .accessibilityValue(inbox.unread > 0 ? "\(inbox.unread) da leggere" : "")
                        IconKey(.settings, "Impostazioni") { router.open(.settings(.home)) }
                    }
                    .id("top")
                    VStack(alignment: .leading, spacing: 0) {
                        CallHero()
                        PhoneCallKey().padding(.top, 15)
                        ChatList { withAnimation(.easeOut(duration: 0.18)) { isSearching = true } }.padding(.top, 20)
                    }
                    .padding(.horizontal, Theme.margin)
                    .padding(.bottom, 24)
                }
            }
            .refreshable { await refresh() }
            .onChange(of: router.topRequests) {
                if router.tab == .claude { withAnimation(Theme.Motion.panel) { scroller.scrollTo("top", anchor: .top) } }
            }
            .task { if LaunchOptions.step == "older" { try? await Task.sleep(for: .seconds(2)); scroller.scrollTo("finished", anchor: .top) } }
        }
    }

    private var isLost: Bool {
        switch connection.state {
        case .offline, .needsRepair, .outdatedPC: true
        default: false
        }
    }

    private var status: String {
        let name = connection.pcName ?? "Il PC"
        return switch connection.state {
        case .online: "\(name) è acceso, puoi chiamare"
        case .searching: "Cerco il PC…"
        case .reconnecting: "Ricollego il PC…"
        case .unpaired: "Nessun PC collegato"
        case .needsRepair, .outdatedPC, .offline: "\(name) non risponde"
        }
    }

    private func refresh() async {
        if !connection.isOnline { connection.kick() }
        await inbox.refresh()
    }
}

/// The open chats, then the finished ones, older and older while scrolling.
private struct ChatList: View {
    let search: () -> Void
    @Environment(Connection.self) private var connection
    @Environment(ClaudeInbox.self) private var inbox

    var body: some View {
        let open = inbox.open, closed = inbox.closed
        let toRead = open.filter(\.unread).count
        LazyVStack(alignment: .leading, spacing: 0) {
            SectionTitle("Chat aperte sul PC", detail: toRead > 0 ? "\(toRead) da leggere" : nil, isLive: true).padding(.bottom, 2)
            if let old = staleness { Text(old).type(.note).foregroundStyle(Theme.text2).padding(.bottom, 4) }
            if open.isEmpty { nothingOpen }
            rows(open)
            if !closed.isEmpty {
                HStack {
                    SectionTitle("Chat finite")
                    IconKey(.search, "Cerca nelle chat", action: search)
                }
                .padding(.top, 18)
                .id("finished")
                rows(closed)
                if inbox.hasOlder {
                    LoadingRows(rows: 2).id(inbox.closed.count).task { await inbox.loadOlder() }
                }
            }
        }
        .opacity(connection.isOnline ? 1 : 0.6)
        .animation(.easeOut(duration: 0.2), value: connection.isOnline)
        .animation(Theme.Motion.list, value: open.map(\.id))
    }

    private func rows(_ chats: [PCChat]) -> some View {
        ForEach(chats) { chat in
            VStack(spacing: 0) {
                ChatLink(chat: chat)
                ChatRowLine(isWorking: chat.state == .working && connection.isOnline)
            }
        }
    }

    /// What is on the page is old: say how old.
    private var staleness: String? {
        guard !connection.isOnline, let last = inbox.refreshedAt else { return nil }
        return "Aggiornato \(CallHero.moment(last))"
    }

    @ViewBuilder private var nothingOpen: some View {
        if inbox.refreshedAt == nil, connection.isOnline {
            LoadingRows()
        } else if inbox.refreshedAt == nil {
            Text("Qui trovi le chat di Claude appena il PC risponde.").type(.secondary).foregroundStyle(Theme.text2).padding(.vertical, 14)
        } else {
            EmptyNote(glyph: .chats, title: "Nessuna chat aperta", text: "Apri Claude sul PC, oppure chiamalo da qui.")
        }
    }
}

/// A row that opens its chat; held down it offers the rest.
struct ChatLink: View {
    let chat: PCChat
    @Environment(Router.self) private var router
    @Environment(CallCenter.self) private var call
    @Environment(Connection.self) private var connection
    @Environment(ClaudeInbox.self) private var inbox

    var body: some View {
        Button { router.claude.append(.chat(chat.id)) } label: { ChatRow(chat: chat) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("chat-row")
            .contextMenu {
                if connection.isOnline { Button("Chiama Claude su questa chat") { call.start(.pc, chat: chat.id) } }
                if chat.unread { Button("Segna come letta") { inbox.markRead(chat.id) } }
                let isMuted = inbox.isMuted(chat.id)
                Button(isMuted ? "Avvisami di nuovo" : "Non avvisarmi di questa chat") { Task { await inbox.mute(chat.id, !isMuted) } }
            }
    }
}

/// Looks for words in the titles and in the messages of every chat.
private struct ChatSearch: View {
    let close: () -> Void
    @Environment(ClaudeInbox.self) private var inbox
    @Environment(Connection.self) private var connection
    @State private var words = ""
    @State private var found: [PCChat]?
    @State private var problem: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    Icon(.search, size: 20).foregroundStyle(Theme.light)
                    TextField(text: $words, prompt: .prompt("Cerca nelle chat")) { Text("Cerca nelle chat") }
                        .focused($isFocused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                    if !words.isEmpty {
                        Button { words = "" } label: { Icon(.close, size: 16).foregroundStyle(Theme.text2).frame(width: 32, height: 44).contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Cancella")
                    }
                }
                .fieldFrame(focused: isFocused)
                Button("Annulla", action: close).type(.key).foregroundStyle(Theme.light).buttonStyle(.plain).frame(minHeight: 44)
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) { results }
                    .padding(.horizontal, Theme.margin)
                    .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .task(id: words) { await look() }
        .onAppear {
            if LaunchOptions.step == "search-found" { words = "foto" } else if LaunchOptions.step == "search-empty" { words = "astronave" } else { isFocused = true }
        }
    }

    @ViewBuilder private var results: some View {
        if let problem {
            EmptyNote(glyph: .warning, title: "Non riesco a cercare", text: problem, key: "Riprova", isMain: false) { Task { await look() } }
        } else if let found, !words.isEmpty {
            if found.isEmpty { EmptyNote(glyph: .search, title: "Non trovo niente", text: "Nessuna chat contiene «\(words)».") }
            ForEach(found) { chat in
                ChatLink(chat: chat)
                ChatRowLine(isWorking: chat.state == .working)
            }
        } else if !words.isEmpty {
            LoadingRows()
        }
    }

    private func look() async {
        let words = words.trimmingCharacters(in: .whitespaces)
        problem = nil
        guard !words.isEmpty else { return found = nil }
        // The user is still writing.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do {
            found = ChatShelf.sorted(try await inbox.search(words))
        } catch is CancellationError {
        } catch {
            connection.report(error)
            problem = (error as? BridgeError)?.message ?? "Riprova tra poco."
        }
    }
}
