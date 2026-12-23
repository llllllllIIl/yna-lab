import Foundation

/// A month of the library.
struct MonthKey: Hashable, Comparable, Sendable {
    let year: Int
    let month: Int

    init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    /// "2025-08", as it is written in the journal and in the settings.
    init?(_ text: String) {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, (1...12).contains(parts[1]) else { return nil }
        self.init(year: parts[0], month: parts[1])
    }

    var text: String { "\(year)-\(month < 10 ? "0" : "")\(month)" }
    /// Agosto 2025
    var title: String { "\(name.capitalized) \(year)" }
    /// agosto
    var name: String { PhotoText.months[month - 1] }

    static func < (a: MonthKey, b: MonthKey) -> Bool { (a.year, a.month) < (b.year, b.month) }
}

/// A group of photos to go through.
enum TidyScope: Hashable, Sendable {
    case month(MonthKey)
    case undated
    case screenshots
    case heavyVideos
    case everything

    init?(_ text: String) {
        switch text {
        case "undated": self = .undated
        case "screenshots": self = .screenshots
        case "videos": self = .heavyVideos
        case "all": self = .everything
        default:
            guard let key = MonthKey(text) else { return nil }
            self = .month(key)
        }
    }

    var text: String {
        switch self {
        case .month(let key): key.text
        case .undated: "undated"
        case .screenshots: "screenshots"
        case .heavyVideos: "videos"
        case .everything: "all"
        }
    }

    var title: String {
        switch self {
        case .month(let key): key.title
        case .undated: "Senza data"
        case .screenshots: "Screenshot"
        case .heavyVideos: "Video pesanti"
        case .everything: "Tutte le foto"
        }
    }
}

/// The library as it was read: newest first, with the month of every photo.
struct PhotoIndex: Sendable {
    private(set) var items: [PhotoItem] = []
    private(set) var months: [MonthKey?] = []
    private(set) var places: [String: Int] = [:]

    static let empty = PhotoIndex()
    private init() {}

    init(_ unsorted: [PhotoItem], calendar: Calendar = .current) {
        items = unsorted.sorted { ($0.date ?? .distantPast, $0.id) > ($1.date ?? .distantPast, $1.id) }
        places = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Asking the calendar for every photo is slow: once for each month is enough.
        var span: DateInterval?
        var key: MonthKey?
        months = items.map { item in
            guard let date = item.date else { return nil }
            if let span, let key, date >= span.start, date < span.end { return key }
            let c = calendar.dateComponents([.year, .month], from: date)
            span = calendar.dateInterval(of: .month, for: date)
            key = MonthKey(year: c.year ?? 0, month: c.month ?? 1)
            return key
        }
    }

    subscript(id: String) -> PhotoItem? { places[id].map { items[$0] } }
    func month(of id: String) -> MonthKey? { places[id].flatMap { months[$0] } }
    func contains(_ id: String) -> Bool { places[id] != nil }

    func applying(removed: Set<String>, updated: [PhotoItem]) -> PhotoIndex {
        let fresh = Set(updated.map(\.id))
        return PhotoIndex(items.filter { !removed.contains($0.id) && !fresh.contains($0.id) } + updated)
    }

    /// From this size a video is worth looking at when space is needed.
    static let heavy: Int64 = 50_000_000

    /// The photos of a group in the order they are shown: a month from its first day, the videos from the largest.
    func ids(in scope: TidyScope, sizes: [String: Int64]) -> [String] {
        switch scope {
        case .month(let key): zip(items, months).filter { $1 == key }.map { $0.0.id }.reversed()
        case .undated: zip(items, months).filter { $1 == nil }.map { $0.0.id }
        case .screenshots: items.filter(\.isScreenshot).map(\.id)
        case .heavyVideos:
            items.filter { $0.isVideo && (sizes[$0.id] ?? 0) >= Self.heavy }
                .sorted { (sizes[$0.id] ?? 0, $0.id) > (sizes[$1.id] ?? 0, $1.id) }.map(\.id)
        case .everything: items.map(\.id)
        }
    }
}

enum MonthOrder: String, CaseIterable, Sendable {
    case heaviest, newest, oldest

    var title: String {
        switch self {
        case .heaviest: "Dal più pesante"
        case .newest: "Dal più recente"
        case .oldest: "Dal più vecchio"
        }
    }
}

/// How a group of photos stands.
struct GroupSummary: Equatable, Identifiable, Sendable {
    let scope: TidyScope
    /// Present in the library.
    var present = 0
    /// Kept or in the bin, still in the library.
    var decided = 0
    /// Already deleted for good through the app.
    var freed = Decisions.Freed()
    /// Of the photos present; nil until all of them were measured.
    var bytes: Int64?
    /// A good guess from the measures of the photos, only to put the months in order.
    var weight: Int64 = 0
    var cover: String?

    var id: TidyScope { scope }
    var total: Int { present + freed.count }
    var done: Int { decided + freed.count }
    var isStarted: Bool { done > 0 }
    var isFinished: Bool { decided == present }
    var progress: Double { total == 0 ? 0 : Double(done) / Double(total) }

    /// 58, circa 21 GB
    var amount: String { PhotoText.count(present) + size }
    /// 1.106 foto, circa 8,2 GB; 640 di 812, circa 5,9 GB; Finito, liberati 2,6 GB
    var details: String {
        if isFinished { return freed.bytes > 0 ? "Finito, liberati \(PhotoText.size(freed.bytes))" : "Finito" }
        return (isStarted ? "\(PhotoText.count(done)) di \(PhotoText.count(total))" : "\(PhotoText.count(present)) foto") + size
    }
    private var size: String { bytes.map { ", circa \(PhotoText.size($0))" } ?? "" }
}

/// Everything the home of the photos shows, worked out away from the screen.
struct PhotosOverview: Equatable, Sendable {
    var count = 0
    var bytes: Int64?
    var hero: GroupSummary?
    var months: [GroupSummary] = []
    var undated: GroupSummary?
    var screenshots: GroupSummary?
    /// nil until the videos are measured.
    var videos: GroupSummary?

    init() {}

    /// - last: the group opened most recently, shown first while it is not finished.
    init(_ index: PhotoIndex, decisions: Decisions, sizes: [String: Int64], order: MonthOrder, last: TidyScope?) {
        count = index.items.count
        var groups: [MonthKey: Tally] = [:]
        var loose = Tally(), shots = Tally(), films = Tally(), all: Int64? = 0
        var videosMeasured = true
        for (item, month) in zip(index.items, index.months) {
            let size = sizes[item.id]
            let choice = decisions[item.id]
            if let month { groups[month, default: Tally()].add(item, size, choice) } else { loose.add(item, size, choice) }
            if item.isScreenshot { shots.add(item, size, choice) }
            if item.isVideo {
                if size == nil { videosMeasured = false }
                if let size, size >= PhotoIndex.heavy { films.add(item, size, choice) }
            }
            if let sum = all, let size { all = sum + size } else { all = nil }
        }
        bytes = all
        for key in decisions.freed.keys.compactMap(MonthKey.init) where groups[key] == nil { groups[key] = Tally() }
        var rows = groups.map { $1.summary(.month($0), freed: decisions.freed[$0.text]) }
        switch order {
        case .heaviest: rows.sort { ($0.weight, $0.scope.text) > ($1.weight, $1.scope.text) }
        case .newest: rows.sort { $0.scope.text > $1.scope.text }
        case .oldest: rows.sort { $0.scope.text < $1.scope.text }
        }
        // The one in progress, otherwise the heaviest one still to do.
        let open = rows.filter { !$0.isFinished }
        hero = open.first { $0.scope == last && $0.isStarted }
            ?? open.max { ($0.weight, $0.scope.text) < ($1.weight, $1.scope.text) }
        months = rows.filter { $0.scope != hero?.scope }
        undated = loose.present > 0 ? loose.summary(.undated, freed: nil) : nil
        screenshots = shots.summary(.screenshots, freed: nil)
        videos = videosMeasured ? films.summary(.heavyVideos, freed: nil) : nil
    }

    private struct Tally {
        var present = 0
        var decided = 0
        var bytes: Int64? = 0
        var weight: Int64 = 0
        var cover: PhotoItem?
        var coverScore = 0

        mutating func add(_ item: PhotoItem, _ size: Int64?, _ choice: PhotoChoice?) {
            present += 1
            if choice != nil { decided += 1 }
            if let sum = bytes, let size { bytes = sum + size } else { bytes = nil }
            weight += size ?? Self.guess(item)
            let score = Self.beauty(item, choice)
            if cover == nil || score > coverScore {
                cover = item
                coverScore = score
            }
        }

        func summary(_ scope: TidyScope, freed: Decisions.Freed?) -> GroupSummary {
            GroupSummary(scope: scope, present: present, decided: decided, freed: freed ?? .init(), bytes: bytes, weight: weight, cover: cover?.id)
        }

        private static func guess(_ item: PhotoItem) -> Int64 {
            item.isVideo ? Int64(max(1, item.duration) * 2_000_000) : Int64(item.pixelWidth * item.pixelHeight / 4)
        }

        /// The picture that stands for the group: a favourite, a real photo, the richest one. Never one going to the bin, if there is another.
        private static func beauty(_ item: PhotoItem, _ choice: PhotoChoice?) -> Int {
            var score = min(99, item.pixelWidth * item.pixelHeight / 1_000_000)
            if item.isFavorite || choice == .love { score += 400 }
            if !item.isScreenshot { score += 200 }
            if choice != .bin { score += 1000 }
            let ratio = Double(max(item.pixelWidth, item.pixelHeight)) / Double(max(1, min(item.pixelWidth, item.pixelHeight)))
            if ratio > 2.2 { score -= 150 }
            return score
        }
    }
}

/// The bin in numbers: what takes the space.
struct BinSummary: Equatable, Sendable {
    /// From the largest.
    private(set) var videos: [PhotoItem] = []
    private(set) var photos: [PhotoItem] = []
    private(set) var videoBytes: Int64 = 0
    private(set) var photoBytes: Int64 = 0
    /// Some sizes are not known yet: the sum is "almeno".
    private(set) var isPartial = false

    var bytes: Int64 { videoBytes + photoBytes }
    var count: Int { videos.count + photos.count }

    init(_ items: [PhotoItem], sizes: [String: Int64]) {
        for item in items {
            let size = sizes[item.id]
            if size == nil { isPartial = true }
            if item.isVideo {
                videos.append(item)
                videoBytes += size ?? 0
            } else {
                photos.append(item)
                photoBytes += size ?? 0
            }
        }
        videos = videos.enumerated().sorted { (sizes[$0.element.id] ?? 0, -$0.offset) > (sizes[$1.element.id] ?? 0, -$1.offset) }.map(\.element)
    }

    /// Widths of the pieces of the bar, one for each video and one for all the photos: true proportions, none thinner than `least`.
    static func widths(_ sizes: [Int64], in width: CGFloat, gap: CGFloat = 3, least: CGFloat = 3) -> [CGFloat] {
        let sum = sizes.reduce(0, +)
        guard sum > 0 else { return sizes.map { _ in 0 } }
        let free = width - gap * CGFloat(sizes.count - 1)
        var widths = sizes.map { max(least, free * CGFloat(Double($0) / Double(sum))) }
        // What the thin pieces took is given back by the widest one.
        if let widest = widths.indices.max(by: { widths[$0] < widths[$1] }) {
            widths[widest] = max(least, widths[widest] - (widths.reduce(0, +) - free))
        }
        return widths
    }

    /// "3 video sono il 98% dello spazio"
    var share: String? {
        guard bytes > 0, !videos.isEmpty, !photos.isEmpty, !isPartial else { return nil }
        // With some photos beside them the videos are never the whole.
        let percent = min(99, Int((Double(videoBytes) / Double(bytes) * 100).rounded()))
        return videos.count == 1 ? "1 video è il \(percent)% dello spazio" : "\(PhotoText.count(videos.count)) video sono il \(percent)% dello spazio"
    }
}
