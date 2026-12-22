// CleanupDeck.swift
/// The queue of one scope plus the decisions of the whole library.
struct CleanupDeck: Equatable {
    enum Choice: String, Equatable { case keep, trash, favorite, skip }
    struct Step: Equatable { let id: String; var choice: Choice }
    static let visible = 3

    private(set) var kept: Set<String>
    private(set) var trash: [String]            // oldest decision first
    private(set) var order: [String] = []
    private(set) var cursor = 0
    private(set) var history: [Step] = []
    private var trashed: Set<String>

    init(kept: Set<String> = [], trash: [String] = []) {
        self.kept = kept; self.trash = trash; trashed = Set(trash)
    }

    var current: String? { cursor < order.count ? order[cursor] : nil }
    var stack: ArraySlice<String> { order[cursor..<min(cursor + Self.visible, order.count)] }
    var remaining: Int { order.count - cursor }
    var canUndo: Bool { !history.isEmpty }
    func isDecided(_ id: String) -> Bool { kept.contains(id) || trashed.contains(id) }

    mutating func open(_ ids: [String]) {
        order = ids.filter { !isDecided($0) }; cursor = 0; history = []
    }

    /// Refuses a card that is not the current one: a late tap or a stale view can never decide.
    mutating func decide(_ id: String, _ choice: Choice) -> Bool {
        guard current == id else { return false }
        history.append(Step(id: id, choice: choice)); cursor += 1
        switch choice {
        case .keep, .favorite: kept.insert(id)
        case .trash: trash.append(id); trashed.insert(id)
        case .skip: break
        }
        return true
    }

    mutating func undo() -> Step? {
        guard let step = history.popLast() else { return nil }
        cursor -= 1
        forget(step.id)
        return step
    }

    /// From the review grid: the item is kept, and a later undo stays coherent.
    mutating func restore(_ id: String) {
        guard trashed.contains(id) else { return }
        forget(id); kept.insert(id)
        if let i = history.lastIndex(where: { $0.id == id }) { history[i].choice = .keep }
    }

    /// Items that no longer exist: deleted by us, by the Photos app or by another device.
    mutating func gone(_ ids: Set<String>) {
        cursor -= order[..<cursor].reduce(0) { $0 + (ids.contains($1) ? 1 : 0) }
        order.removeAll { ids.contains($0) }
        history.removeAll { ids.contains($0.id) }
        trash.removeAll { ids.contains($0) }
        trashed.subtract(ids); kept.subtract(ids)
    }

    /// New photos go behind the visible cards, never under the user's finger.
    mutating func add(_ ids: [String]) {
        let known = Set(order)
        let new = ids.filter { !known.contains($0) && !isDecided($0) }
        order.insert(contentsOf: new, at: min(cursor + Self.visible, order.count))
    }

    private mutating func forget(_ id: String) {
        kept.remove(id)
        if trashed.remove(id) != nil { trash.removeAll { $0 == id } }
    }
}
