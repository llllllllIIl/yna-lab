import BackgroundTasks
import Observation
import UIKit

/// Claude's chats on the PC and what they want to tell the user, always up to date while the app is open.
@MainActor
@Observable
final class ClaudeInbox {
    private var memory: ChatMemory { didSet { if !LaunchOptions.demo || LaunchOptions.pc == nil { store.save(memory) } } }
    private(set) var isRefreshing = false
    private(set) var isLoadingOlder = false
    /// Which news the PC tells; nil until it is read.
    private(set) var settings: NoticeSettings?

    @ObservationIgnored let pictures: ChatPictures
    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private let router: Router
    @ObservationIgnored private let banners: Banners
    @ObservationIgnored private let phone: ChatAlerts
    @ObservationIgnored private let store: ChatStore
    @ObservationIgnored private var talks: [String: ChatTalk] = [:]
    @ObservationIgnored private var recent: [String] = []
    @ObservationIgnored private var refreshing: Task<Bool, Never>?
    /// The call covers everything: its chats are read there.
    @ObservationIgnored var isCovered: () -> Bool = { false }

    init(connection: Connection, events: EventStream, router: Router, banners: Banners, notifications: PhoneNotifications, store: ChatStore? = nil) {
        self.connection = connection
        self.router = router
        self.banners = banners
        let store = store ?? ChatStore()
        self.store = store
        var memory = store.load()
        if LaunchOptions.demo { (memory.drafts, memory.told) = ([:], []) }
        self.memory = memory
        pictures = ChatPictures(connection: connection)
        phone = ChatAlerts(notifications)
        phone.answered = { [weak self] in await self?.answered($0) }
        phone.start()
        events.onEvent { [weak self] in self?.receive($0) }
    }

    // MARK: Chats

    /// All the known ones, in the order of the list.
    var chats: [PCChat] { open + closed }
    var open: [PCChat] { memory.shelf.open }
    var closed: [PCChat] { memory.shelf.closed }
    var hasOlder: Bool { !memory.shelf.isComplete && memory.shelf.end != nil }
    /// When the PC gave the list for the last time.
    var refreshedAt: Date? { memory.refreshedAt }

    func chat(_ id: String) -> PCChat? { memory.shelf.chats.first { $0.id == id } }

    /// Reads the lists again. Asking twice waits for the first; false when the PC did not answer.
    @discardableResult
    func refresh() async -> Bool {
        if let refreshing { return await refreshing.value }
        isRefreshing = true
        let task = Task {
            defer {
                refreshing = nil
                isRefreshing = false
            }
            do {
                let client = connection.client
                async let chats = client.chats(limit: ChatShelf.page)
                async let notices = client.notifications()
                let (page, news) = try await (chats, notices)
                memory.shelf.take(first: page)
                take(news)
                memory.refreshedAt = Now.date
                return true
            } catch {
                if !(error is CancellationError) { connection.report(error) }
                return false
            }
        }
        refreshing = task
        return await task.value
    }

    func loadOlder() async {
        guard hasOlder, !isLoadingOlder, let end = memory.shelf.end else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            memory.shelf.take(older: try await connection.client.chats(before: end, limit: ChatShelf.page))
        } catch {
            if !(error is CancellationError) { connection.report(error) }
        }
    }

    /// Chats with these words in the title or in the messages.
    func search(_ words: String) async throws -> [PCChat] { try await connection.client.chats(query: words) }

    func markRead(_ id: String) {
        let news = notices.filter { $0.chat.id == id && !$0.read }.map(\.id)
        guard chat(id)?.unread ?? false || !news.isEmpty else { return }
        memory.shelf.markRead(id)
        markLocally(news)
        Task { await quietly { try await $0.markRead(chat: id) } }
    }

    /// The conversation, the same while somebody uses it.
    func talk(_ id: String) -> ChatTalk {
        if let known = talks[id] { return known }
        let talk = ChatTalk(id: id, chat: chat(id), draft: memory.drafts[id] ?? "", connection: connection) { [weak self] draft in
            self?.memory.drafts[id] = draft.isEmpty ? nil : draft
        } chatChanged: { [weak self] chat in
            guard let self else { return }
            var chat = chat
            // The page may have left the PC just before the mark was taken away here.
            if let old = self.chat(id), !old.unread, old.updatedAt == chat.updatedAt { chat.unread = false }
            memory.shelf.put(chat)
        }
        talks[id] = talk
        recent.append(id)
        for old in recent.dropLast(8) where !(talks[old]?.isBusy ?? false) {
            talks[old] = nil
            recent.removeAll { $0 == old }
        }
        return talk
    }

    // MARK: News

    var notices: [ChatNotice] { memory.notices }
    var unread: Int { memory.unread }

    func markNoticesRead(_ ids: [String]) {
        markLocally(ids)
        Task { await quietly { try await $0.markNotificationsRead(ids) } }
    }

    func markAllRead() {
        markLocally(notices.filter { !$0.read }.map(\.id))
        Task { await quietly { try await $0.markAllNotificationsRead() } }
    }

    func loadSettings() async {
        await quietly { [weak self] in
            let new = try await $0.noticeSettings()
            self?.settings = new
        }
    }

    /// Shown at once; put back when the PC does not take it.
    func change(_ edit: (inout NoticeSettings) -> Void) {
        guard var new = settings, let old = settings else { return }
        edit(&new)
        settings = new
        Task {
            do {
                try await connection.client.setNoticeSettings(new)
            } catch {
                if settings == new { settings = old }
                connection.report(error)
                banners.problem(error)
            }
        }
    }

    func isMuted(_ chat: String) -> Bool { settings?.muted.contains(chat) ?? false }

    func mute(_ chat: String, _ isOn: Bool) async {
        if settings == nil { await loadSettings() }
        change { settings in
            settings.muted.removeAll { $0 == chat }
            if isOn { settings.muted.append(chat) }
        }
    }

    // MARK: From the PC

    private func receive(_ event: BridgeEvent) {
        switch event {
        case .hello(let unread, let chats):
            memory.shelf.take(open: chats)
            chats.forEach { talks[$0.id]?.receive($0) }
            setUnread(unread)
            Task { await refresh() }
        case .chat(let chat):
            memory.shelf.put(chat)
            talks[chat.id]?.receive(chat)
        case .notice(let notice, let unread):
            memory.notices.removeAll { $0.id == notice.id }
            memory.notices.insert(notice, at: 0)
            setUnread(unread)
            tell(notice)
        case .noticeWithdrawn(let id, let unread):
            memory.notices.removeAll { $0.id == id }
            setUnread(unread)
            phone.cancel([id])
        case .read(let ids, let unread):
            markLocally(ids)
            setUnread(unread)
        case .delivery(let delivery): talks.values.forEach { $0.receive(delivery) }
        case .reset: Task { await refresh() }
        case .voices, .trouble: break
        }
    }

    private func take(_ news: [ChatNotice]) {
        memory.notices = news
        setUnread(news.filter { !$0.read }.count)
        // With the app open they are all in the list.
        if isInFront { news.forEach { remember($0.id) } }
        phone.cancel(news.filter(\.read).map(\.id))
    }

    private func markLocally(_ ids: [String]) {
        for i in memory.notices.indices where ids.contains(memory.notices[i].id) { memory.notices[i].read = true }
        setUnread(memory.notices.filter { !$0.read }.count)
        phone.cancel(ids)
    }

    private func setUnread(_ count: Int) {
        if memory.unread != count { memory.unread = count }
        phone.setBadge(count)
    }

    /// Once for each: with a banner while the app is used, with a notification of the iPhone otherwise.
    private func tell(_ notice: ChatNotice) {
        guard !notice.read, !memory.told.contains(notice.id) else { return }
        remember(notice.id)
        guard isInFront else { return post(notice) }
        // After a while away many come together: they are in the list, with their mark.
        guard abs(Now.date.timeIntervalSince(notice.at)) < 180, !isReading(notice.chat.id) else { return }
        let news = ChatWords.news(notice)
        if notice.kind != .done { Haptics.warning() }
        banners.show(Banners.Banner(title: news.title, detail: news.text, glyph: notice.kind.glyph, key: news.key, isLive: true,
                                    isProblem: notice.kind == .failed) { [router] in router.open(.chat(notice.chat.id)) })
    }

    private func post(_ notice: ChatNotice) {
        // A question waiting on the PC cannot be answered with words from here.
        let canAnswer = notice.kind != .approval && chat(notice.chat.id)?.reply.first != .screen
        Task {
            let picture = notice.images.first
            let data = if let picture { try? await connection.client.image(chat: notice.chat.id, image: picture.id, width: 800) } else { Data?.none }
            await phone.post(notice, picture: data, canAnswer: canAnswer)
        }
    }

    private func remember(_ id: String) {
        guard !memory.told.contains(id) else { return }
        memory.told = memory.told.suffix(199) + [id]
    }

    private var isInFront: Bool { UIApplication.shared.applicationState == .active }

    private func isReading(_ chat: String) -> Bool {
        router.tab == .claude && router.cover == nil && router.settings == nil && router.claude.last == .chat(chat) && !isCovered()
    }

    private func answered(_ answer: ChatAlerts.Answer) async {
        switch answer {
        case .open(let chat): router.open(chat.map(Route.chat) ?? .notices)
        case .read(let chat):
            await waitForPC()
            markRead(chat)
            await quietly { try await $0.markRead(chat: chat) }
        case .reply(let chat, let title, let text):
            await waitForPC()
            if await talk(chat).sendNow(text) { markRead(chat) } else { await phone.postUnsent(chat: chat, title: title) }
        }
    }

    // MARK: In the background

    static let refreshTask = "com.ynalab.app.refresh"

    /// Asks iOS for a moment in the background to look for news. When it comes is decided by the iPhone.
    func scheduleRefresh() {
        #if !targetEnvironment(simulator)
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    func refreshInBackground() async {
        scheduleRefresh()
        guard connection.isPaired, !isInFront else { return }
        await waitForPC()
        guard connection.isOnline, let news = try? await connection.client.notifications(limit: 20) else { return }
        take(news)
        for notice in news.reversed() where !notice.read && !memory.told.contains(notice.id) && Now.date.timeIntervalSince(notice.at) < 86400 {
            remember(notice.id)
            post(notice)
        }
        // The pictures of the notifications are still on their way.
        try? await Task.sleep(for: .seconds(4))
    }

    /// iOS opened the app without showing it: the PC has still to be found.
    private func waitForPC() async {
        guard !connection.isOnline else { return }
        connection.kick()
        for _ in 0..<40 where !connection.isOnline { try? await Task.sleep(for: .milliseconds(200)) }
    }

    /// Something asked by a page of the chats did not work.
    func tell(_ error: Error) { banners.problem(error) }

    private func quietly(_ work: @MainActor (BridgeClient) async throws -> Void) async {
        do { try await work(connection.client) } catch { connection.report(error) }
    }
}
