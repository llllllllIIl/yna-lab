import AVFoundation
import Photos
import QuartzCore
import XCTest
@testable import YNALab

/// The cards in the hand: nothing is lost, nothing is decided twice, a picture never lands on another photo.
@MainActor
final class PhotoSessionTests: XCTestCase {
    private var library = FakeLibrary()
    private var model: PhotosModel!
    private var clock: HandClock!
    private var folder = URL.temporaryDirectory
    private var defaults: UserDefaults!
    /// Later than the cards, that are laid before the test has its hands on the clock.
    private var now = CACurrentMediaTime() + 60

    private func open(_ count: Int = 8) async -> TidySession {
        folder = URL.temporaryDirectory.appending(path: "session-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defaults = UserDefaults(suiteName: "session-tests-\(UUID().uuidString)")
        library.items = (0..<count).map { n in
            PhotoItem(id: "p\(n)", date: Date(timeIntervalSince1970: 1_755_000_000 + Double(n) * 60), pixelWidth: 3024, pixelHeight: 4032)
        }
        return await reopen()
    }

    private func reopen() async -> TidySession {
        model = PhotosModel(library: library, folder: folder, defaults: defaults, banners: Banners())
        await model.opened()
        let session = TidySession(.everything, model: model, clock: clock)
        session.engine.time = { [unowned self] in self.now }
        // `.everything` begins with the newest: p7, p6, …
        library.answerAll()
        now += 1
        return session
    }

    override func setUp() async throws { clock = HandClock() }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func swipe(_ session: TidySession, _ x: CGFloat, _ y: CGFloat = 0, speed: CGFloat = 0) {
        session.engine.dragBegan(at: CGPoint(x: 200, y: 200), translation: .zero)
        session.engine.dragMoved(CGPoint(x: x, y: y))
        session.engine.dragEnded(velocity: CGPoint(x: speed, y: 0))
    }

    private func press(_ session: TidySession, _ side: SwipeSide) -> Bool {
        now += 0.3
        return session.engine.press(side)
    }

    func testTheSwipeDecidesTheCardInFront() async {
        let session = await open()
        XCTAssertEqual(session.current?.id, "p7")
        swipe(session, -140)
        XCTAssertEqual(model.decisions["p7"], .bin)
        XCTAssertEqual(session.current?.id, "p6")
        swipe(session, 140)
        XCTAssertEqual(model.decisions["p6"], .keep)
        swipe(session, 5, -140)
        XCTAssertEqual(model.decisions["p5"], .love)
        await Task.yield()
        swipe(session, 60)
        XCTAssertNil(model.decisions["p4"], "too short: it comes back")
        XCTAssertEqual(session.number, 4)
        XCTAssertEqual(session.total, 8)
    }

    func testAFlickInARowNeverWaits() async {
        let session = await open(20)
        for _ in 0..<10 { swipe(session, -40, speed: -1500) }
        XCTAssertEqual(model.bin.count, 10)
        XCTAssertEqual(Set(model.bin.map(\.id)).count, 10)
        XCTAssertEqual(session.current?.id, "p9")
        clock.run(2)
        XCTAssertEqual(session.engine.cards.count, 3)
        XCTAssertFalse(clock.isRunning, "nothing is left running when everything is still")
    }

    func testADoubleTouchOfAKeyDecidesOnePhoto() async {
        let session = await open()
        XCTAssertTrue(press(session, .left))
        XCTAssertFalse(session.engine.press(.left))
        XCTAssertEqual(model.bin.map(\.id), ["p7"])
        XCTAssertTrue(press(session, .left))
        XCTAssertEqual(model.bin.count, 2)
    }

    func testUndoCatchesACardThatIsStillLeaving() async {
        let session = await open()
        let card = session.engine.front
        swipe(session, -140, speed: -1200)
        clock.run(0.05)
        XCTAssertTrue(card?.isLeaving == true)
        session.undo()
        XCTAssertTrue(session.engine.front === card, "it is the same card, not a copy")
        XCTAssertNil(model.decisions["p7"])
        clock.run(2)
        XCTAssertEqual(card?.pose.offset, .zero)
        XCTAssertEqual(session.engine.cards.map(\.id), ["p7", "p6", "p5"])
    }

    func testUndoBringsTheCardBackFromTheSideItLeft() async {
        let session = await open()
        swipe(session, -140)
        clock.run(2)
        XCTAssertFalse(session.engine.cards.contains { $0.id == "p7" })
        session.undo()
        XCTAssertLessThan(session.engine.front?.pose.offset.x ?? 0, -300)
        XCTAssertEqual(session.engine.front?.signal.side, .left)
        clock.run(2)
        XCTAssertEqual(session.engine.front?.pose.offset, .zero)
        XCTAssertEqual(session.engine.front?.signal.side, SwipeSide.none)
    }

    func testAnInterruptedSwipeDecidesNothing() async {
        let session = await open()
        session.engine.dragBegan(at: CGPoint(x: 200, y: 200), translation: .zero)
        session.engine.dragMoved(CGPoint(x: -200, y: 0))
        session.engine.dragCancelled()
        clock.run(2)
        XCTAssertEqual(session.current?.id, "p7")
        XCTAssertTrue(model.decisions.entries.isEmpty)
        XCTAssertEqual(session.engine.front?.pose.offset, .zero)
    }

    func testACardCanBeCaughtWhileItComesBack() async {
        let session = await open()
        swipe(session, 80)
        clock.run(0.06)
        let before = session.engine.front?.pose.offset.x ?? 0
        XCTAssertNotEqual(before, 0)
        session.engine.dragBegan(at: CGPoint(x: 200 + before, y: 200), translation: CGPoint(x: 3, y: 0))
        XCTAssertEqual(session.engine.front?.pose.offset.x ?? 0, before, accuracy: 12, "no jump under the finger")
    }

    func testAPictureNeverLandsOnAnotherPhoto() async {
        _ = await open(0)
        library.isSlow = true
        library.items = (0..<6).map { PhotoItem(id: "q\($0)", date: Date(timeIntervalSince1970: 1_755_000_000 + Double($0)), pixelWidth: 100, pixelHeight: 100) }
        let slow = await reopen(answering: false)
        let first = slow.engine.front
        XCTAssertNil(first?.media.image)
        // It cannot be thrown away before it has been seen.
        XCTAssertFalse(press(slow, .left))
        XCTAssertEqual(slow.engine.refusal, .notSeen)
        clock.run(2)
        XCTAssertTrue(press(slow, .right))
        library.answerAll()
        for card in slow.engine.cards { XCTAssertEqual(card.media.id, card.id) }
        for (id, picture) in library.sent { XCTAssertTrue(slow.media(id).image == nil || slow.media(id).image === picture) }
    }

    private func reopen(answering: Bool) async -> TidySession {
        model = PhotosModel(library: library, folder: folder, defaults: defaults, banners: Banners())
        await model.opened()
        let session = TidySession(.everything, model: model, clock: clock)
        session.engine.time = { [unowned self] in self.now }
        if answering { library.answerAll() }
        return session
    }

    func testASmallPictureNeverReplacesAGoodOne() {
        let media = CardMedia(id: "a"), good = Self.square(8), small = Self.square(2)
        media.offer(.good(good))
        media.offer(.small(small))
        media.offer(.missing)
        XCTAssertTrue(media.image === good)
        XCTAssertNil(media.problem)
        let cloud = CardMedia(id: "b")
        cloud.offer(.small(small))
        cloud.offer(.progress(0.4))
        XCTAssertEqual(cloud.progress, 0.4)
        cloud.offer(.inCloud)
        XCTAssertEqual(cloud.problem, .onlyInCloud)
        XCTAssertNil(cloud.progress)
        cloud.offer(.good(good))
        XCTAssertNil(cloud.problem)
    }

    func testWhatWasDecidedIsThereWhenTheAppOpensAgain() async {
        let session = await open()
        swipe(session, -140)
        swipe(session, 140)
        model.flush()
        let again = await reopen()
        XCTAssertEqual(again.current?.id, "p5")
        XCTAssertEqual(model.bin.map(\.id), ["p7"])
        XCTAssertEqual(again.number, 3)
        again.undo()
        XCTAssertEqual(again.current?.id, "p6", "also the way back is still there")
    }

    func testAfterTheBinIsEmptiedUndoSkipsWhatIsGone() async {
        let session = await open()
        swipe(session, -140)
        swipe(session, 140)
        swipe(session, -140)
        model.tidy(.everything)
        let shown = model.session
        let emptied = await model.empty(model.bin)
        XCTAssertTrue(emptied)
        XCTAssertEqual(library.deleted, ["p7", "p5"])
        XCTAssertEqual(shown?.current?.id, "p4")
        shown?.undo()
        XCTAssertEqual(shown?.current?.id, "p6")
        XCTAssertEqual(model.decisions.freed.values.first?.count, 2)
        XCTAssertFalse(shown?.canUndo ?? true)
    }

    func testARefusalOfTheUserKeepsTheBin() async {
        let session = await open()
        swipe(session, -140)
        library.answer = .cancelled
        let emptied = await model.empty(model.bin)
        XCTAssertFalse(emptied)
        XCTAssertEqual(model.bin.map(\.id), ["p7"])
    }

    func testAPhotoThatCannotBeDeletedResists() async {
        library.isLocked = true
        let session = await open()
        try? await Task.sleep(for: .milliseconds(150))
        session.engine.dragBegan(at: CGPoint(x: 200, y: 200), translation: .zero)
        session.engine.dragMoved(CGPoint(x: -400, y: 0))
        XCTAssertGreaterThan(session.engine.front?.pose.offset.x ?? -999, -90)
        XCTAssertEqual(session.engine.refusal, .cannotDelete)
        session.engine.dragEnded(velocity: CGPoint(x: -3000, y: 0))
        XCTAssertNil(model.decisions["p7"])
        library.isLocked = false
    }

    func testPhotosDeletedElsewhereDisappear() async {
        let session = await open()
        model.tidy(.everything)
        session.follow(removed: ["p7", "p5"], updated: [])
        XCTAssertEqual(session.current?.id, "p6")
        clock.run(1)
        XCTAssertEqual(session.engine.cards.map(\.id), ["p6", "p4", "p3"])
    }

    fileprivate static func square(_ side: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }
}

/// A clock moved by the test.
@MainActor
private final class HandClock: FrameClock {
    var onFrame: ((Double) -> Void)?
    private(set) var isRunning = false
    func start() { isRunning = true }
    func stop() { isRunning = false }

    func run(_ seconds: Double) {
        for _ in 0..<Int(seconds * 120) where isRunning { onFrame?(1 / 120) }
    }
}

/// A library that answers when the test wants.
private final class FakeLibrary: PhotoLibrary, @unchecked Sendable {
    var items: [PhotoItem] = []
    var isSlow = false
    var isLocked = false
    var answer: DeletionResult?
    private(set) var deleted: [String] = []
    private(set) var sent: [String: UIImage] = [:]
    private var waiting: [(id: String, request: Request, step: @MainActor (PictureStep) -> Void)] = []

    final class Request: PhotoRequest, @unchecked Sendable {
        var isCancelled = false
        func cancel() { isCancelled = true }
    }

    func access() -> PhotoAccess { .full }
    func askAccess() async -> PhotoAccess { .full }
    func read(_ progress: @escaping @Sendable (Int, Int) -> Void) async -> [PhotoItem] { items }
    func changes() -> AsyncStream<LibraryChange> { AsyncStream { _ in } }
    func sizes(of ids: [String]) async -> [String: Int64] { Dictionary(uniqueKeysWithValues: ids.map { ($0, 4_000_000) }) }
    func canDelete(_ id: String) async -> Bool { !isLocked }
    func setFavorite(_ id: String, _ on: Bool) async -> Bool { true }
    func export(_ id: String) async -> URL? { nil }

    func delete(_ ids: [String]) async -> DeletionResult {
        if let answer { return answer }
        deleted = ids
        items.removeAll { ids.contains($0.id) }
        return .done(removed: Set(ids), refused: [])
    }

    @MainActor
    func picture(_ id: String, pixels: CGSize, fills: Bool, cloud: Bool, _ step: @escaping @MainActor (PictureStep) -> Void) -> PhotoRequest {
        let request = Request()
        if isSlow { waiting.append((id, request, step)) } else { step(.good(PhotoSessionTests.square(4))) }
        return request
    }

    @MainActor
    func answerAll() {
        for one in waiting.reversed() where !one.request.isCancelled {
            let picture = PhotoSessionTests.square(4)
            sent[one.id] = picture
            one.step(.good(picture))
        }
        waiting = []
    }

    @MainActor
    func video(_ id: String, _ done: @escaping @MainActor (AVPlayerItem?) -> Void) -> PhotoRequest { Request() }
    @MainActor
    func livePhoto(_ id: String, pixels: CGSize, _ done: @escaping @MainActor (PHLivePhoto?) -> Void) -> PhotoRequest { Request() }
}
