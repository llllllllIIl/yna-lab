import Foundation

/// The "Tinder" queue for photos, independent of PhotoKit: which item is on top, what was kept,
/// what is waiting in the trash, and undo.
struct SwipeDeck: Equatable {
    enum Choice: Equatable { case keep, delete }

    private(set) var ids: [String]
    private(set) var position = 0
    private(set) var kept: Set<String>
    private(set) var trash: [String] = []
    private var history: [(id: String, choice: Choice)] = []

    init(ids: [String], alreadyKept: Set<String> = []) {
        self.ids = ids.filter { !alreadyKept.contains($0) }
        kept = alreadyKept
    }

    var current: String? { ids.indices.contains(position) ? ids[position] : nil }
    var next: String? { ids.indices.contains(position + 1) ? ids[position + 1] : nil }
    var remaining: Int { max(0, ids.count - position) }
    var canUndo: Bool { !history.isEmpty }

    mutating func swipe(_ choice: Choice) {
        guard let id = current else { return }
        switch choice {
        case .keep: kept.insert(id)
        case .delete: trash.append(id)
        }
        history.append((id, choice))
        position += 1
    }

    mutating func undo() {
        guard let last = history.popLast() else { return }
        switch last.choice {
        case .keep: kept.remove(last.id)
        case .delete: trash.removeAll { $0 == last.id }
        }
        position = max(0, position - 1)
    }

    /// After the system deleted them (or the user restored them all).
    mutating func clearTrash() { trash.removeAll() }

    static func == (a: SwipeDeck, b: SwipeDeck) -> Bool {
        a.ids == b.ids && a.position == b.position && a.kept == b.kept && a.trash == b.trash
    }
}
