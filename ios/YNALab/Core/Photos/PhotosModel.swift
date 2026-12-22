import Foundation
import Observation
import UIKit

/// The photo library being tidied: what was kept, what is in the bin, where the user had arrived.
/// Nothing leaves the library until the user empties the bin and iOS has asked for confirmation.
@MainActor
@Observable
final class PhotosModel {
    enum Phase: Equatable {
        case waiting
        /// Photos read so far, and how many there are.
        case reading(Int, Int)
        case ready
    }

    private(set) var access: PhotoAccess
    private(set) var phase = Phase.waiting
    private(set) var index = PhotoIndex.empty
    private(set) var decisions = Decisions()
    private(set) var sizes: [String: Int64] = [:]
    private(set) var overview = PhotosOverview()
    /// The group being tidied; it stays when the page is closed, with its photos and its way back.
    private(set) var session: TidySession?
    private(set) var isEmptying = false
    /// Nothing decided yet in this app: a few words explain the gesture.
    private(set) var isFirstTime = false
    /// The first photo thrown away: for a moment the app says that it was not deleted.
    private(set) var explainsTheBin = false
    var order: MonthOrder {
        didSet {
            defaults.set(order.rawValue, forKey: "photoMonthOrder")
            refreshOverview()
        }
    }

    @ObservationIgnored let library: PhotoLibrary
    @ObservationIgnored let sound: AudioSessionOwner?
    @ObservationIgnored let thumbs: PhotoThumbs
    @ObservationIgnored private let banners: Banners
    @ObservationIgnored private let journal: DecisionJournal
    @ObservationIgnored private let store: PhotoSizes
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var measuring: Task<Void, Never>?
    @ObservationIgnored private var counting: Task<Void, Never>?
    @ObservationIgnored private var mustCount = false
    @ObservationIgnored private var isTidying = false
    @ObservationIgnored private var knowsTheBin = false
    @ObservationIgnored private var asked: Set<String> = []

    convenience init(banners: Banners, sound: AudioSessionOwner) {
        let place = Self.place()
        self.init(library: place.library, folder: place.folder, defaults: .standard, banners: banners, sound: sound)
    }

    init(library: PhotoLibrary, folder: URL, defaults: UserDefaults, banners: Banners, sound: AudioSessionOwner? = nil) {
        self.library = library
        self.defaults = defaults
        self.banners = banners
        self.sound = sound
        thumbs = PhotoThumbs(library)
        journal = DecisionJournal(file: folder.appending(path: "decisions.txt"))
        store = PhotoSizes(library, file: folder.appending(path: "sizes.txt"))
        order = defaults.string(forKey: "photoMonthOrder").flatMap(MonthOrder.init(rawValue:)) ?? .heaviest
        access = library.access()
    }

    /// Where photos and decisions are. In the simulator the pictures use an invented library and a folder of their own.
    private static func place() -> (library: PhotoLibrary, folder: URL) {
        let support = URL.applicationSupportDirectory.appending(path: "Photos", directoryHint: .isDirectory)
        #if targetEnvironment(simulator)
        if LaunchOptions.demo { return SampleLibrary.place() }
        #endif
        return (PhotoKitLibrary(), support)
    }

    // MARK: Opening

    /// The first page that needs the photos calls it; the library is read once and then followed.
    func open() {
        guard access.canRead, opening == nil else { return }
        opening = Task { await read(again: false) }
    }

    func askAccess() async {
        access = await library.askAccess()
        open()
    }

    func becameActive() {
        // The permission may have been changed in the Settings.
        let now = library.access()
        guard now != access else { return }
        access = now
        if now.canRead, phase != .ready { open() } else if now.canRead { opening = Task { await read(again: true) } }
    }

    /// Waits until the photos are there.
    func opened() async {
        open()
        await opening?.value
    }

    private func read(again: Bool) async {
        if !again {
            phase = .reading(0, 0)
            let older = defaults.stringArray(forKey: "photoSwipeKept") ?? []
            decisions = await Task.detached { [journal] in journal.load(older: older) }.value
            isFirstTime = decisions.entries.isEmpty && decisions.freed.isEmpty
            knowsTheBin = !decisions.freed.isEmpty || !decisions.bin.isEmpty
        }
        if following == nil {
            let changes = library.changes()
            following = Task { [weak self] in
                for await change in changes { await self?.follow(change) }
            }
        }
        let items = await library.read { [weak self] done, total in
            Task { @MainActor in
                guard let self, case .reading(let before, _) = self.phase, done > before else { return }
                self.phase = .reading(done, total)
            }
        }
        let new = await Task.detached(priority: .userInitiated) { PhotoIndex(items) }.value
        let gone = Set(index.items.map(\.id)).subtracting(items.map(\.id))
        index = new
        sizes = await store.known(for: items)
        // The home and the tidying page both begin from it.
        if !again { overview = await count() }
        phase = .ready
        session?.follow(removed: gone, updated: [])
        if again { refreshOverview() }
        measure()
    }

    private func follow(_ change: LibraryChange) async {
        switch change {
        case .everything: await read(again: true)
        case .some(let removed, let updated):
            guard phase == .ready else { return }
            let old = index
            index = await Task.detached(priority: .userInitiated) { old.applying(removed: removed, updated: updated) }.value
            // An edited photo takes another space.
            for item in updated where old[item.id]?.modified != item.modified { sizes[item.id] = nil }
            session?.follow(removed: removed, updated: updated)
            refreshOverview()
            measure()
        }
    }

    /// Conto le foto, 3.120 di 8.412
    var countingText: String? {
        guard case .reading(let done, let total) = phase, total > 0 else { return nil }
        return "Conto le foto, \(PhotoText.count(done)) di \(PhotoText.count(total))"
    }

    // MARK: Decisions

    /// Photos waiting in the bin of the app, in the order they were put there.
    var bin: [PhotoItem] { decisions.bin.compactMap { index[$0] } }
    var binCount: Int { phase == .ready ? decisions.entries.reduce(0) { $0 + ($1.value.choice == .bin && index.contains($1.key) ? 1 : 0) } : 0 }

    func record(_ id: String, _ choice: PhotoChoice) {
        write([.choice(id, choice)])
        if choice == .love { Task { await library.setFavorite(id, true) } }
        if choice == .bin, !knowsTheBin { explainTheBin() }
        isFirstTime = false
    }

    /// Under the card and not above it: a banner would cover the way out and the bin itself.
    private func explainTheBin() {
        knowsTheBin = true
        explainsTheBin = true
        UIAccessibility.post(notification: .announcement, argument: PhotoText.binNotice)
        Task {
            try? await Task.sleep(for: .seconds(5))
            explainsTheBin = false
        }
    }

    func takeBack(_ id: String) {
        if decisions[id] == .love { Task { await library.setFavorite(id, false) } }
        write([.undo(id)])
    }

    private func write(_ lines: [JournalLine]) {
        for line in lines { decisions.apply(line) }
        journal.add(lines)
    }

    /// Nothing given to the journal is still on its way to the disk.
    func flush() { journal.flush() }

    // MARK: Going through a group

    /// Goes on with the group already open, with the month in progress, or with the one that weighs the most.
    func tidy(_ scope: TidyScope? = nil) {
        guard phase == .ready else { return }
        guard let wanted = scope ?? session?.scope ?? overview.hero?.scope ?? (index.items.isEmpty ? nil : .everything) else { return }
        if session?.scope == wanted, session?.isFinished == false { return }
        session?.close()
        // Screenshots and videos do not take the place of the month in progress.
        if case .month = wanted { defaults.set(wanted.text, forKey: "photoScope") }
        session = TidySession(wanted, model: self)
    }

    func enter() { isTidying = true }

    /// The page was closed: the group stays, with its way back, and the counts of the home follow what was decided.
    func leave() {
        isTidying = false
        session?.rest()
        flush()
        refreshOverview()
    }

    /// The month to propose after one is finished: the one before it, otherwise the next still to do.
    func next(after scope: TidyScope) -> GroupSummary? {
        let open = ([overview.hero].compactMap(\.self) + overview.months).filter { $0.scope != scope && $0.present > 0 && !isDone($0.scope) }
        guard case .month(let key) = scope else { return open.first }
        let before = open.filter { if case .month(let other) = $0.scope { other < key } else { false } }
        return before.max { $0.scope.text < $1.scope.text } ?? open.first
    }

    private func isDone(_ scope: TidyScope) -> Bool {
        index.ids(in: scope, sizes: sizes).allSatisfy { decisions[$0] != nil }
    }

    // MARK: The bin

    func keep(_ ids: [String]) { write(ids.map { .choice($0, .keep) }) }
    func throwAway(_ ids: [String]) { write(ids.map { .choice($0, .bin) }) }

    /// Asks iOS to delete them: its question is the only confirmation. True when they are gone.
    func empty(_ items: [PhotoItem]) async -> Bool {
        guard !items.isEmpty, !isEmptying else { return false }
        isEmptying = true
        defer { isEmptying = false }
        switch await library.delete(items.map(\.id)) {
        case .cancelled:
            banners.show("Non ho eliminato nulla", "È tutto ancora nel cestino.", glyph: .info)
            return false
        case .failed:
            banners.problem("Non sono riuscito a eliminare", "È tutto ancora nel cestino. Riprova tra poco.")
            return false
        case .silent:
            banners.problem("iOS non ha risposto", "Non ho eliminato nulla. Riavvia l'iPhone, poi riprova.")
            return false
        case .done(let removed, let refused):
            let gone = items.filter { removed.contains($0.id) }
            let bytes = gone.reduce(Int64(0)) { $0 + (sizes[$1.id] ?? 0) }
            write(gone.map { .deleted($0.id, month: index.month(of: $0.id)?.text ?? "", bytes: sizes[$0.id] ?? 0) } + refused.map { .choice($0, .keep) })
            flush()
            index = index.applying(removed: removed, updated: [])
            session?.follow(removed: removed, updated: [])
            refreshOverview()
            tell(gone.count, bytes, refused: refused.count)
            return !gone.isEmpty
        }
    }

    private func tell(_ count: Int, _ bytes: Int64, refused: Int) {
        if count > 0 {
            Haptics.success()
            let freed = bytes > 0 ? "Liberati circa \(PhotoText.size(bytes, fine: true))" : nil
            let left = refused == 0 ? nil : refused == 1 ? "1 non si può eliminare: l'ho tenuta" : "\(PhotoText.count(refused)) non si possono eliminare: le ho tenute"
            let title = count == 1 ? "1 elemento eliminato" : "\(PhotoText.count(count)) elementi eliminati"
            banners.show(title, [freed, left].compactMap(\.self).joined(separator: ". "))
        } else {
            banners.problem("Non si possono eliminare", "Arrivano dal computer o da un album condiviso: le ho tenute.")
        }
    }

    // MARK: Sizes and counts

    /// The photos about to be seen are measured before all the others.
    func measureSoon(_ ids: [String]) {
        let items = ids.compactMap { index[$0] }.filter { sizes[$0.id] == nil && !asked.contains($0.id) }
        guard !items.isEmpty else { return }
        asked.formUnion(items.map(\.id))
        Task { sizes.merge(await store.measure(items)) { _, new in new } }
    }

    /// Videos first: they take most of the space. A few photos at a time, so that everything else goes on.
    private func measure() {
        guard measuring == nil else { return }
        measuring = Task(priority: .utility) { [weak self] in
            while let self, let part = self.unmeasured(), !Task.isCancelled {
                let new = await self.store.measure(part)
                // A photo that cannot be measured must not be asked for again and again.
                self.asked.formUnion(part.map(\.id))
                self.sizes.merge(new) { _, new in new }
                self.refreshOverview()
            }
            self?.measuring = nil
        }
    }

    private func unmeasured() -> [PhotoItem]? {
        func missing(_ item: PhotoItem) -> Bool { sizes[item.id] == nil && !asked.contains(item.id) }
        var part = Array(index.items.lazy.filter { $0.isVideo && missing($0) }.prefix(40))
        if part.isEmpty { part = Array(index.items.lazy.filter { missing($0) }.prefix(200)) }
        return part.isEmpty ? nil : part
    }

    private func count() async -> PhotosOverview {
        let (index, decisions, sizes, order) = (index, decisions, sizes, order)
        let last = defaults.string(forKey: "photoScope").flatMap(TidyScope.init)
        return await Task.detached(priority: .userInitiated) {
            PhotosOverview(index, decisions: decisions, sizes: sizes, order: order, last: last)
        }.value
    }

    /// One count at a time, away from the screen; not while photos are being tidied, nobody sees it then.
    func refreshOverview() {
        guard counting == nil else {
            mustCount = true
            return
        }
        guard phase == .ready, !isTidying || overview.count == 0 else { return }
        counting = Task {
            repeat {
                mustCount = false
                let new = await count()
                if new != overview { overview = new }
            } while mustCount
            counting = nil
        }
    }
}
