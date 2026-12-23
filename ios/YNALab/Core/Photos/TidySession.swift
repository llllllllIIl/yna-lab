import Foundation
import Observation

/// A group of photos being gone through. Decisions are taken here and only here, one at a time and in order.
@MainActor
@Observable
final class TidySession {
    /// A photo of the strip under the card.
    struct Frame: Identifiable, Equatable {
        let id: String
        /// From the one in front: negative the ones already decided.
        let place: Int
        let choice: PhotoChoice?
    }

    let scope: TidyScope
    let engine: DeckEngine
    let video: CardVideo
    let live: CardLiveMotion
    private(set) var deck: TidyDeck
    @ObservationIgnored let pictures: CardPictures
    @ObservationIgnored private unowned let model: PhotosModel

    init(_ scope: TidyScope, model: PhotosModel, clock: FrameClock? = nil) {
        self.scope = scope
        self.model = model
        engine = DeckEngine(clock: clock)
        video = CardVideo(model.library, sound: model.sound)
        live = CardLiveMotion(model.library)
        pictures = CardPictures(model.library)
        let ids = model.index.ids(in: scope, sizes: model.sizes)
        deck = TidyDeck(done: model.decisions.inOrder(ids.filter { model.decisions[$0] != nil }),
                        ahead: ids.filter { model.decisions[$0] == nil })
        engine.decide = { [weak self] id, side in self?.decide(id, side) ?? false }
        lay(animated: false)
    }

    // MARK: What is seen

    var current: PhotoItem? { deck.current.flatMap { model.index[$0] } }
    /// The photos of this group deleted for good before now still count: the total does not shrink while tidying.
    private var freed: Decisions.Freed {
        if case .month(let key) = scope { model.decisions.freed[key.text] ?? .init() } else { .init() }
    }
    var number: Int { min(total, deck.done.count + freed.count + 1) }
    var total: Int { deck.order.count + freed.count }
    var isFinished: Bool { deck.current == nil }
    var canUndo: Bool { deck.canUndo }

    func media(_ id: String) -> CardMedia { pictures.media(id) }

    func strip(around reach: Int) -> [Frame] {
        let first = max(0, deck.cursor - reach), last = min(deck.order.count, deck.cursor + reach + 1)
        guard first < last else { return [] }
        return (first..<last).map { place in
            let id = deck.order[place]
            return Frame(id: id, place: place - deck.cursor, choice: place < deck.cursor ? model.decisions[id] : nil)
        }
    }

    /// What this group gave so far: deleted for good, and waiting in the bin.
    var freedBytes: Int64 { freed.bytes }
    var binned: [String] { deck.done.filter { model.decisions[$0] == .bin } }

    // MARK: Decisions

    /// Called by the engine for the card in front, at the moment it is let go.
    private func decide(_ id: String, _ side: SwipeSide) -> Bool {
        guard side != .none, let item = model.index[id], deck.decide(id) else { return false }
        let choice: PhotoChoice = switch side {
        case .left: .bin
        // One that was a favourite already is only kept: undoing must not take the heart away.
        case .up: item.isFavorite ? .keep : .love
        default: .keep
        }
        model.record(id, choice)
        lay()
        return true
    }

    func undo() {
        guard let id = deck.undo() else { return }
        bringBack(id)
    }

    /// One of the photos already decided comes back in front.
    func goBack(to id: String) {
        guard deck.comeBack(to: id) else { return }
        bringBack(id)
    }

    private func bringBack(_ id: String) {
        guard let item = model.index[id] else { return lay() }
        let side: SwipeSide = switch model.decisions[id] {
        case .bin: .left
        case .love: .up
        default: .right
        }
        model.takeBack(id)
        engine.recall(item, media: pictures.media(id), from: side)
        lay()
    }

    /// A photo that cannot be seen now is left for another time.
    func skip() {
        guard let id = deck.current, deck.skip(id) else { return }
        lay()
    }

    func retry() {
        guard let id = deck.current else { return }
        pictures.retry(id)
    }

    /// The card in front is held still: if it is a Live Photo it moves, once.
    func playLive() {
        guard let front = engine.front, front.phase == .resting, front.item.kind == .live else { return }
        live.play(front.id, pixels: pictures.box)
    }

    // MARK: The library changes

    /// Photos gone, edited or taken in the meantime, here or on another device.
    func follow(removed: Set<String>, updated: [PhotoItem]) {
        deck.remove(removed)
        let known = Set(deck.order)
        for item in updated where known.contains(item.id) { pictures.refresh(item.id) }
        let fresh = Set(updated.map(\.id)).subtracting(known).filter { model.decisions[$0] == nil }
        if !fresh.isEmpty { deck.add(model.index.ids(in: scope, sizes: model.sizes).filter { fresh.contains($0) }) }
        lay()
    }

    /// Puts on the table the card in front and the ones under it, and prepares the pictures around.
    private func lay(animated: Bool = true) {
        let ahead = deck.ahead.prefix(9)
        pictures.keep(ahead: Array(ahead), behind: Array(deck.done.suffix(3)))
        engine.show(ahead.prefix(TidyDeck.visible).compactMap { id in
            model.index[id].map { ($0, pictures.media(id)) }
        }, animated: animated)
        model.measureSoon(Array(ahead.prefix(4)))
    }

    /// Nobody is looking at it: nothing plays.
    func rest() {
        video.stop()
        live.stop()
    }

    func close() {
        rest()
        pictures.drop()
    }
}
