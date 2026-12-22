enum PhotoAccess: Equatable, Sendable { case notAsked, denied, restricted, limited, full }
enum DeletionResult: Equatable, Sendable {
    case done(removed: Set<String>, refused: Set<String>)     // refused = not deletable, still in the library
    case cancelled                                             // the user said no in the iOS alert
    case notResponding
    case failed(String)
}
struct LibraryChange: Sendable { var removed: Set<String>; var inserted: [PhotoItem]; var changed: [PhotoItem]; var reloadAll: Bool }

protocol PhotoLibraryProviding: Sendable {
    func access() -> PhotoAccess
    func requestAccess() async -> PhotoAccess
    /// First the newest undecided items (fast), then the whole index.
    func index(skipping decided: Set<String>) -> AsyncStream<[PhotoItem]>
    func changes() -> AsyncStream<LibraryChange>
    func delete(_ ids: [String]) async -> DeletionResult
    func setFavorite(_ id: String, _ on: Bool) async -> Bool
}
