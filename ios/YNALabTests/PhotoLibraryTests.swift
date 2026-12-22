import XCTest
@testable import YNALab

/// What is remembered of the photos, and how it is counted and said.
final class PhotoLibraryTests: XCTestCase {
    private var folder = URL.temporaryDirectory

    override func setUp() {
        folder = URL.temporaryDirectory.appending(path: "photo-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private var file: URL { folder.appending(path: "decisions.txt") }

    // MARK: Journal

    func testEveryDecisionIsThereAfterTheAppIsClosed() {
        let journal = DecisionJournal(file: file)
        XCTAssertTrue(journal.load().entries.isEmpty)
        journal.add([.choice("a", .bin)])
        journal.add([.choice("b", .keep), .choice("c", .love)])
        journal.add([.undo("b"), .choice("d", .bin), .deleted("a", month: "2025-08", bytes: 4_200_000)])
        journal.flush()
        let again = DecisionJournal(file: file).load()
        XCTAssertNil(again["a"])
        XCTAssertNil(again["b"])
        XCTAssertEqual(again["c"], .love)
        XCTAssertEqual(again.bin, ["d"])
        XCTAssertEqual(again.freed["2025-08"], .init(count: 1, bytes: 4_200_000))
    }

    func testALineCutInHalfSpoilsNothing() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("T\ta\nK\tb\nT\tc/L0/0".utf8).write(to: file)
        let journal = DecisionJournal(file: file)
        XCTAssertEqual(journal.load().bin, ["a"])
        journal.add([.choice("d", .bin)])
        journal.flush()
        XCTAssertEqual(DecisionJournal(file: file).load().bin, ["a", "d"])
    }

    func testWhatVersionOneKeptIsTakenInOnce() {
        let first = DecisionJournal(file: file).load(older: ["x", "y"])
        XCTAssertEqual(first["x"], .keep)
        let journal = DecisionJournal(file: file)
        _ = journal.load(older: ["x", "y"])
        journal.add([.undo("x")])
        journal.flush()
        XCTAssertNil(DecisionJournal(file: file).load(older: ["x", "y"])["x"])
    }

    func testALongJournalIsRewrittenWithTheSameMeaning() throws {
        let journal = DecisionJournal(file: file)
        _ = journal.load()
        for n in 0..<1500 { journal.add([.choice("p\(n % 40)", n % 3 == 0 ? .bin : .keep)]) }
        journal.flush()
        let before = DecisionJournal(file: file).load()
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").count
        XCTAssertEqual(lines, 40)
        let after = DecisionJournal(file: file).load()
        XCTAssertEqual(after.bin, before.bin)
        XCTAssertEqual(after.entries.mapValues(\.choice), before.entries.mapValues(\.choice))
    }

    // MARK: Months

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }()

    private func photo(_ id: String, _ year: Int, _ month: Int, _ day: Int, video: Bool = false, shot: Bool = false) -> PhotoItem {
        PhotoItem(id: id, date: calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)), kind: video ? .video : .photo,
                  pixelWidth: 3024, pixelHeight: 4032, duration: video ? 60 : 0, isScreenshot: shot)
    }

    private var index: PhotoIndex {
        PhotoIndex([photo("a", 2025, 8, 1), photo("b", 2025, 8, 20), photo("v", 2025, 8, 31, video: true), photo("c", 2025, 7, 3, shot: true),
                    photo("d", 2024, 12, 31), PhotoItem(id: "z", date: nil, pixelWidth: 10, pixelHeight: 10)], calendar: calendar)
    }

    func testTheGroups() {
        let sizes: [String: Int64] = ["v": 188_000_000, "a": 4_000_000]
        XCTAssertEqual(index.ids(in: .month(MonthKey(year: 2025, month: 8)), sizes: sizes), ["a", "b", "v"], "from the first day")
        XCTAssertEqual(index.ids(in: .screenshots, sizes: sizes), ["c"])
        XCTAssertEqual(index.ids(in: .heavyVideos, sizes: sizes), ["v"])
        XCTAssertEqual(index.ids(in: .heavyVideos, sizes: [:]), [])
        XCTAssertEqual(index.ids(in: .undated, sizes: sizes), ["z"])
        XCTAssertEqual(index.ids(in: .everything, sizes: sizes).first, "v")
        for scope in [TidyScope.month(MonthKey(year: 2024, month: 3)), .undated, .screenshots, .heavyVideos, .everything] {
            XCTAssertEqual(TidyScope(scope.text), scope)
        }
        XCTAssertNil(TidyScope("2024-13"))
    }

    func testTheIndexFollowsTheLibrary() {
        let after = index.applying(removed: ["a"], updated: [photo("n", 2025, 8, 5), photo("b", 2025, 9, 1)])
        XCTAssertEqual(after.ids(in: .month(MonthKey(year: 2025, month: 8)), sizes: [:]), ["n", "v"])
        XCTAssertEqual(after.month(of: "b"), MonthKey(year: 2025, month: 9))
        XCTAssertFalse(after.contains("a"))
    }

    func testTheHomeShowsTheMonthInProgressThenTheHeaviest() {
        var decisions = Decisions()
        let sizes: [String: Int64] = ["a": 4_000_000, "b": 4_000_000, "v": 100_000_000, "c": 1_000_000, "d": 500_000_000, "z": 1000]
        var home = PhotosOverview(index, decisions: decisions, sizes: sizes, order: .heaviest, last: nil)
        XCTAssertEqual(home.hero?.scope, .month(MonthKey(year: 2024, month: 12)))
        XCTAssertEqual(home.count, 6)
        XCTAssertEqual(home.bytes, 609_001_000)
        XCTAssertEqual(home.videos?.present, 1)
        let august = TidyScope.month(MonthKey(year: 2025, month: 8))
        decisions.apply(.choice("a", .keep))
        decisions.apply(.freed(month: "2025-08", count: 3, bytes: 9_000_000))
        home = PhotosOverview(index, decisions: decisions, sizes: sizes, order: .newest, last: august)
        XCTAssertEqual(home.hero?.scope, august)
        XCTAssertEqual(home.hero?.done, 4)
        XCTAssertEqual(home.hero?.total, 6)
        XCTAssertEqual(home.hero?.details, "4 di 6, circa 108 MB")
        XCTAssertEqual(home.months.map(\.scope.text), ["2025-07", "2024-12"])
        for id in ["b", "v"] { decisions.apply(.choice(id, .keep)) }
        home = PhotosOverview(index, decisions: decisions, sizes: [:], order: .oldest, last: august)
        XCTAssertNotEqual(home.hero?.scope, august, "a finished month is no longer proposed")
        XCTAssertNil(home.bytes)
        XCTAssertNil(home.videos)
        XCTAssertEqual(home.months.last?.details, "Finito, liberati 9 MB")
    }

    // MARK: Words and numbers

    func testNumbersAreWrittenAsInItaly() {
        XCTAssertEqual(PhotoText.count(8412), "8.412")
        XCTAssertEqual(PhotoText.count(1_000_007), "1.000.007")
        XCTAssertEqual(PhotoText.size(4_210_000), "4,2 MB")
        XCTAssertEqual(PhotoText.size(188_000_000), "188 MB")
        XCTAssertEqual(PhotoText.size(9_800_000_000), "9,8 GB")
        XCTAssertEqual(PhotoText.size(21_000_000_000), "21 GB")
        XCTAssertEqual(PhotoText.size(1_373_900_000, fine: true), "1,37 GB")
        XCTAssertEqual(PhotoText.size(1_012_000_000, fine: true), "1,01 GB")
        XCTAssertEqual(PhotoText.size(0), "0 MB")
        XCTAssertEqual(PhotoText.size(999_900_000), "1 GB")
        XCTAssertEqual(PhotoText.spoken(4_210_000), "4,2 megabyte")
        XCTAssertEqual(PhotoText.length(42), "0:42")
        XCTAssertEqual(PhotoText.length(3723), "1:02:03")
        XCTAssertEqual(PhotoText.items(1), "1 elemento")
        XCTAssertEqual(PhotoText.day(photo("a", 2025, 8, 14).date, calendar: calendar), "14 agosto 2025")
        XCTAssertEqual(MonthKey(year: 2025, month: 8).title, "Agosto 2025")
    }

    func testTheBarOfTheBinIsTrue() {
        let widths = BinSummary.widths([842, 311, 188, 33], in: 353)
        XCTAssertEqual(widths.reduce(0, +) + 9, 353, accuracy: 0.01)
        XCTAssertEqual(widths[0] / widths[1], 842.0 / 311, accuracy: 0.1)
        let thin = BinSummary.widths([1_000_000, 1, 1], in: 353)
        XCTAssertEqual(thin[1], 3)
        XCTAssertEqual(thin.reduce(0, +) + 6, 353, accuracy: 0.01)
        let items = [photo("v", 2025, 8, 1, video: true), photo("w", 2025, 8, 2, video: true), photo("a", 2025, 8, 3)]
        let bin = BinSummary(items, sizes: ["v": 98_000_000, "w": 400_000_000, "a": 2_000_000])
        XCTAssertEqual(bin.videos.map(\.id), ["w", "v"])
        XCTAssertEqual(bin.share, "2 video sono il 99% dello spazio")
        XCTAssertTrue(BinSummary(items, sizes: [:]).isPartial)
    }
}
