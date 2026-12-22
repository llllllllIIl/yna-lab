#if targetEnvironment(simulator)
import AVFoundation
import Photos
import UIKit

/// An invented library for the automatic pictures and the tests of the gestures: the photos of ios/Demo/media/photos, many times.
/// An app in the simulator is a process of the Mac, so it reads them where they are.
final class SampleLibrary: PhotoLibrary, @unchecked Sendable {
    /// Chosen with `-photos`; nothing is the large library of the design.
    enum Variant: String {
        case many
        /// Twelve photos of one month, nothing decided yet.
        case few
        /// A panorama, a long screenshot, a tiny picture.
        case shapes
        case empty, denied, ask, limited
        /// The count stops halfway.
        case reading
        /// The photo in front comes down from iCloud, or cannot be reached.
        case cloud, offline
        /// It comes from the computer and cannot be deleted.
        case locked
        /// What happens when the bin is emptied.
        case refused, silent
        /// The photos of the simulator, through PhotoKit.
        case real
    }

    private struct Sample {
        let item: PhotoItem
        let file: String
        let bytes: Int64
    }

    private let variant: Variant
    private let lock = NSLock()
    private var samples: [String: Sample] = [:]
    private var order: [String] = []
    private var granted: PhotoAccess

    static func place() -> (library: PhotoLibrary, folder: URL) {
        let defaults = UserDefaults.standard
        let variant = defaults.string(forKey: "photos").flatMap(Variant.init) ?? .many
        let folder = URL.temporaryDirectory.appending(path: "sample-photos", directoryHint: .isDirectory)
        // `-photosAgain YES`: the app was closed and opened again, what was decided must still be there.
        let isNew = !defaults.bool(forKey: "photosAgain")
        if isNew {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defaults.removeObject(forKey: "photoScope")
        }
        guard variant != .real else { return (PhotoKitLibrary(), folder) }
        let library = SampleLibrary(variant)
        if isNew { try? Data(library.past().map(\.text).joined().utf8).write(to: folder.appending(path: "decisions.txt")) }
        return (library, folder)
    }

    init(_ variant: Variant) {
        self.variant = variant
        granted = switch variant {
        case .denied: .denied
        case .ask: .notAsked
        case .limited: .limited
        default: .full
        }
        switch variant {
        case .empty: break
        case .few: Self.few.enumerated().forEach { add($1, on: Self.date(2025, 7, 20, 9, $0), bytes: Int64(1_800_000 + $0 * 640_000)) }
        case .shapes: ["panorama", "schermata", "neve", "dune"].enumerated().forEach { add($1, on: Self.date(2025, 7, 20, 9, $0), bytes: 3_100_000) }
        default: fill()
        }
    }

    // MARK: What is in it

    private static let few = ["cima", "panorama", "monti", "video-monti", "colline", "nebbia", "villa", "schermata", "bosco", "lago", "dune", "neve"]

    private static let files: [String: (w: Int, h: Int)] = [
        "aurora": (1080, 1440), "bosco": (1080, 1440), "cima": (900, 1200), "citta": (1080, 1440), "colline": (900, 1200),
        "costa": (1080, 1440), "dune": (1400, 1400), "lago-notte": (960, 960), "lago-rosa-2": (960, 960), "lago-rosa": (960, 960),
        "lago": (1200, 900), "luna": (900, 1200), "montagne-notte": (1920, 1080), "monti": (1440, 1080), "nebbia": (960, 960),
        "neve-2": (960, 960), "neve": (1200, 800), "panorama": (2400, 600), "schermata": (1206, 2622), "tramonto-2": (1080, 1440),
        "tramonto-3": (1080, 1440), "tramonto": (1080, 1440), "villa": (1600, 1000), "video-citta": (720, 1280), "video-monti": (1280, 720),
    ]

    private struct Month {
        let year: Int, month: Int, count: Int
        let megabytes: Double
        var films: [Double] = []
        var shots = 0
        let files: [String]
    }

    private static let landscapes = ["lago", "bosco", "costa", "monti", "nebbia", "colline", "luna", "dune", "lago-rosa", "cima", "villa", "neve"]

    private static var library: [Month] {
        var months = [
            Month(year: 2025, month: 8, count: 1380, megabytes: 9800, films: [842, 311, 188, 520, 410, 366, 290, 214], shots: 48,
                  files: ["tramonto", "costa", "lago-rosa", "dune", "luna", "lago", "tramonto-2", "lago-notte", "tramonto-3", "lago-rosa-2"]),
            Month(year: 2024, month: 12, count: 1106, megabytes: 8200, films: [610, 540, 480, 455, 390, 330, 260, 205], shots: 40,
                  files: ["neve", "montagne-notte", "neve-2", "villa"]),
            Month(year: 2025, month: 7, count: 812, megabytes: 5900, films: [460, 380, 350, 270, 190], shots: 30, files: ["cima", "monti", "panorama", "colline"]),
            Month(year: 2025, month: 6, count: 328, megabytes: 1100, shots: 16, files: ["nebbia", "colline", "lago"]),
            Month(year: 2025, month: 5, count: 531, megabytes: 3400, films: [420, 360, 240], shots: 25, files: ["villa", "bosco", "monti"]),
        ]
        let others = [(2025, 4), (2025, 3), (2024, 11), (2024, 10), (2024, 9), (2025, 1), (2025, 2), (2024, 8), (2024, 7), (2024, 6), (2024, 5), (2024, 4), (2024, 3), (2024, 2)]
        for (place, (year, month)) in others.enumerated() {
            months.append(Month(year: year, month: month, count: place < 13 ? 304 : 303, megabytes: 3050 - Double(place) * 107.7,
                                films: place < 6 ? [430, 370, 300] : [390, 310], shots: place < 12 ? 13 : 13 + (place - 11) / 2,
                                files: Array(landscapes[(place % 6)...].prefix(5))))
        }
        return months
    }

    private static let calendar = Calendar.current

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)) ?? .distantPast
    }

    @discardableResult
    private func add(_ file: String, on date: Date, bytes: Int64, seconds: Double? = nil, shot: Bool? = nil) -> String {
        let id = "S\(order.count)/L0/001"
        let size = Self.files[file] ?? (1000, 1000)
        let isVideo = file.hasPrefix("video")
        let item = PhotoItem(id: id, date: date, kind: isVideo ? .video : .photo, pixelWidth: size.w, pixelHeight: size.h,
                             duration: isVideo ? seconds ?? 42 : 0, isScreenshot: shot ?? (file == "schermata"))
        samples[id] = Sample(item: item, file: file, bytes: bytes)
        order.append(id)
        return id
    }

    private func fill() {
        for month in Self.library {
            let films = Array(month.films.enumerated())
            let shot = 2.63
            let photos = month.count - films.count - month.shots
            let average = (month.megabytes - month.films.reduce(0, +) - shot * Double(month.shots)) / Double(photos)
            let isMain = month.year == 2025 && month.month == 8
            // Where the videos and the screenshots fall among the photos of the month.
            var special: [Int: (file: String, megabytes: Double, seconds: Double?)] = [:]
            for (place, film) in films {
                let at = isMain ? [31, 57, 124, 260, 420, 600, 900, 1200][place] : (place + 1) * month.count / (films.count + 1)
                special[at] = (place % 2 == 0 ? "video-monti" : "video-citta", film, isMain ? [250, 92, 42][min(place, 2)] : (film / 4).rounded())
            }
            var left = month.shots, at = 7
            while left > 0 {
                if special[at % month.count] == nil, !(116...132).contains(at) || !isMain {
                    special[at % month.count] = ("schermata", shot, nil)
                    left -= 1
                }
                at += max(1, month.count / (month.shots + 3))
            }
            for place in 0..<month.count {
                let day = isMain ? Self.mainDate(place) : Self.date(month.year, month.month, 1 + place * 28 / month.count, 8 + place % 13, place * 7 % 60, place % 60)
                if isMain, let near = Self.nearFront[place] {
                    add(near.file, on: day, bytes: Int64(near.megabytes * 1_000_000), seconds: near.seconds)
                } else if let one = special[place] {
                    add(one.file, on: day, bytes: Int64(one.megabytes * 1_000_000), seconds: one.seconds)
                } else {
                    let noise = 0.6 + 0.8 * Double(place * 37 % 101) / 100
                    add(month.files[(place * 7 + place / 5) % month.files.count], on: day, bytes: Int64(average * noise * 1_000_000))
                }
            }
        }
    }

    private static let nearFront: [Int: (file: String, megabytes: Double, seconds: Double?)] = [
        119: ("nebbia", 2.4, nil), 120: ("aurora", 5.2, nil), 121: ("neve", 3.6, nil), 122: ("luna", 3.1, nil),
        123: ("tramonto", 4.2, nil), 124: ("video-monti", 188, 42), 125: ("costa", 3.8, nil), 126: ("tramonto-2", 4.4, nil),
        127: ("villa", 3.9, nil), 128: ("citta", 5.1, nil),
    ]

    private static func mainDate(_ place: Int) -> Date {
        switch place {
        case ..<123: date(2025, 8, 1 + place * 13 / 123, 8 + place % 12, place * 7 % 60)
        case 123: date(2025, 8, 14, 20, 47)
        case 124: date(2025, 8, 15, 11, 5)
        default: date(2025, 8, 15 + (place - 125) * 16 / 1255, 12 + (place - 125) % 79 / 8, (place - 125) % 60)
        }
    }

    /// What had already been decided when the pictures begin.
    private func past() -> [JournalLine] {
        guard ![.few, .shapes, .empty].contains(variant) else { return [] }
        var lines: [JournalLine] = [.freed(month: "2025-06", count: 412, bytes: 2_600_000_000)]
        let thrown: Set = [31, 57, 12, 25, 38, 44, 63, 80, 97, 111, 120, 122]
        for place in 0..<123 { lines.append(.choice("S\(place)/L0/001", thrown.contains(place) ? .bin : .keep)) }
        let july = 1380 + 1106, june = july + 812
        lines += (july..<(july + 640)).map { .choice("S\($0)/L0/001", .keep) }
        lines += (june..<(june + 328)).map { .choice("S\($0)/L0/001", .keep) }
        return lines
    }

    // MARK: PhotoLibrary

    func access() -> PhotoAccess { lock.withLock { granted } }

    func askAccess() async -> PhotoAccess {
        lock.withLock {
            if granted == .notAsked { granted = .full }
            return granted
        }
    }

    func read(_ progress: @escaping @Sendable (Int, Int) -> Void) async -> [PhotoItem] {
        let (items, total) = lock.withLock { (order.compactMap { samples[$0]?.item }, order.count) }
        if variant == .reading {
            progress(3120, total)
            try? await Task.sleep(for: .seconds(3600))
        }
        progress(total, total)
        return items
    }

    func changes() -> AsyncStream<LibraryChange> { AsyncStream { _ in } }

    func sizes(of ids: [String]) async -> [String: Int64] {
        lock.withLock { Dictionary(ids.compactMap { id in samples[id].map { (id, $0.bytes) } }, uniquingKeysWith: { first, _ in first }) }
    }

    func canDelete(_ id: String) async -> Bool { variant != .locked }

    func delete(_ ids: [String]) async -> DeletionResult {
        try? await Task.sleep(for: .milliseconds(400))
        if variant == .refused { return .cancelled }
        if variant == .silent { return .silent }
        lock.withLock {
            let gone = Set(ids)
            order.removeAll { gone.contains($0) }
            for id in ids { samples[id] = nil }
        }
        return .done(removed: Set(ids), refused: [])
    }

    func setFavorite(_ id: String, _ on: Bool) async -> Bool { true }

    @MainActor
    func picture(_ id: String, pixels: CGSize, fills: Bool, cloud: Bool, _ step: @escaping @MainActor (PictureStep) -> Void) -> PhotoRequest {
        let request = SampleRequest()
        guard let file = lock.withLock({ samples[id]?.file }) else {
            Task { step(.missing) }
            return request
        }
        // The one in front of the large library is the one that iCloud has.
        let isFar = !fills && id == "S123/L0/001" && (variant == .cloud || variant == .offline)
        Task {
            if let small = await Self.load(file, side: 220), !request.isCancelled { step(.small(small)) }
            if isFar {
                if variant == .cloud, !request.isCancelled { step(.progress(0.42)) }
                if variant == .offline, !request.isCancelled { step(.inCloud) }
                return
            }
            guard let good = await Self.load(file, side: max(pixels.width, pixels.height) * (fills ? 1.8 : 1)), !request.isCancelled else { return }
            step(.good(good))
        }
        return request
    }

    private static func url(_ file: String) -> URL {
        let sources = URL(filePath: #filePath).deletingLastPathComponent()
        let type = file.hasPrefix("video") ? "mp4" : file == "schermata" ? "png" : "jpg"
        return sources.appending(path: "../../../Demo/media/photos/\(file).\(type)").standardizedFileURL
    }

    private static func load(_ file: String, side: CGFloat) async -> UIImage? {
        if file.hasPrefix("video") {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url(file)))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: side, height: side)
            guard let frame = try? await generator.image(at: .zero) else { return nil }
            return UIImage(cgImage: frame.image)
        }
        return await Task.detached(priority: .userInitiated) {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: Int(side),
                           kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true] as [CFString: Any]
            guard let source = CGImageSourceCreateWithURL(url(file) as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        }.value
    }

    @MainActor
    func video(_ id: String, _ done: @escaping @MainActor (AVPlayerItem?) -> Void) -> PhotoRequest {
        let request = SampleRequest()
        guard let sample = lock.withLock({ samples[id] }) else { return request }
        Task {
            let item = await Self.film(sample.file, seconds: sample.item.duration)
            if !request.isCancelled { done(item) }
        }
        return request
    }

    /// The short clip, as many times as needed for the length that is written on it.
    @MainActor
    private static func film(_ file: String, seconds: Double) async -> AVPlayerItem? {
        let clip = AVURLAsset(url: url(file))
        guard let length = try? await clip.load(.duration), length.seconds > 0.5 else { return nil }
        let film = AVMutableComposition()
        while film.duration.seconds < seconds {
            let left = CMTime(seconds: seconds - film.duration.seconds, preferredTimescale: 600)
            guard (try? await film.insertTimeRange(CMTimeRange(start: .zero, duration: min(length, left)), of: clip, at: film.duration)) != nil else { break }
        }
        return AVPlayerItem(asset: film)
    }

    @MainActor
    func livePhoto(_ id: String, pixels: CGSize, _ done: @escaping @MainActor (PHLivePhoto?) -> Void) -> PhotoRequest { SampleRequest() }

    func export(_ id: String) async -> URL? { lock.withLock { samples[id]?.file }.map(Self.url) }
}

private final class SampleRequest: PhotoRequest, @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}
#endif
