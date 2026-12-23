/// What the user decided about a photo.
enum PhotoChoice: String, Equatable, Sendable {
    case keep = "K"
    /// Kept, and made a favourite by this swipe.
    case love = "L"
    /// Waiting in the bin of the app.
    case bin = "T"
}

/// The photos being gone through: the ones already decided, in the order they were decided, then the ones to see.
/// The first of these is the card in front, and only that one can be decided.
struct TidyDeck: Equatable {
    /// The cards on the table: the one in front and the two under it.
    static let visible = 3

    private(set) var order: [String] = []
    private(set) var cursor = 0

    init(done: [String] = [], ahead: [String] = []) {
        order = done + ahead
        cursor = done.count
    }

    var current: String? { cursor < order.count ? order[cursor] : nil }
    var ahead: ArraySlice<String> { order[cursor...] }
    var done: ArraySlice<String> { order[..<cursor] }
    var canUndo: Bool { cursor > 0 }

    /// Refuses a photo that is not the one in front: a late tap can never decide.
    mutating func decide(_ id: String) -> Bool {
        guard current == id else { return false }
        cursor += 1
        return true
    }

    mutating func undo() -> String? {
        guard cursor > 0 else { return nil }
        cursor -= 1
        return order[cursor]
    }

    /// Takes one of the photos already decided and puts it in front, the others stay decided.
    mutating func comeBack(to id: String) -> Bool {
        guard let place = done.firstIndex(of: id) else { return false }
        order.remove(at: place)
        cursor -= 1
        order.insert(id, at: cursor)
        return true
    }

    /// Leaves the card in front for another time, without deciding.
    mutating func skip(_ id: String) -> Bool {
        guard current == id else { return false }
        order.remove(at: cursor)
        return true
    }

    /// Photos that no longer exist: deleted here, in the Photos app or on another device.
    mutating func remove(_ ids: Set<String>) {
        cursor -= done.reduce(0) { $0 + (ids.contains($1) ? 1 : 0) }
        order.removeAll { ids.contains($0) }
    }

    /// New photos go under the cards on the table, never under the user's finger.
    mutating func add(_ ids: [String]) {
        let known = Set(order)
        order.insert(contentsOf: ids.filter { !known.contains($0) }, at: min(cursor + Self.visible, order.count))
    }
}
