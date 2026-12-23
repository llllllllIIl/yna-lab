import AVFoundation
import Photos
import UIKit

enum PhotoAccess: Equatable, Sendable {
    case notAsked, denied, limited, full

    var canRead: Bool { self == .limited || self == .full }
}

enum DeletionResult: Equatable, Sendable {
    /// `refused`: still in the library, they cannot be deleted from an app.
    case done(removed: Set<String>, refused: Set<String>)
    /// The user said no to iOS.
    case cancelled
    /// iOS neither asked nor answered.
    case silent
    case failed
}

enum LibraryChange: Sendable {
    case some(removed: Set<String>, updated: [PhotoItem])
    /// Too much changed to say what: read everything again.
    case everything
}

/// What arrives while a picture is being loaded. Always on the main actor, a small copy may come before the good one.
enum PictureStep {
    case small(UIImage)
    case good(UIImage)
    /// From iCloud, 0…1.
    case progress(Double)
    /// The good one is only in iCloud and it was not asked for, or it cannot be reached.
    case inCloud
    case missing
}

/// Something asked for that can be given up.
protocol PhotoRequest: AnyObject, Sendable {
    func cancel()
}

/// Where the photos come from: the library of the iPhone, or the invented one of the pictures.
protocol PhotoLibrary: AnyObject, Sendable {
    func access() -> PhotoAccess
    func askAccess() async -> PhotoAccess
    /// Reads everything away from the main thread; `progress` says how many out of how many.
    func read(_ progress: @escaping @Sendable (Int, Int) -> Void) async -> [PhotoItem]
    /// Follows what happens to the photos outside the app, from the last `read` on.
    func changes() -> AsyncStream<LibraryChange>
    func sizes(of ids: [String]) async -> [String: Int64]
    func canDelete(_ id: String) async -> Bool
    func delete(_ ids: [String]) async -> DeletionResult
    func setFavorite(_ id: String, _ on: Bool) async -> Bool
    /// `pixels`: the box it must fill (`fills`) or fit in. Without `cloud` nothing is downloaded.
    @MainActor func picture(_ id: String, pixels: CGSize, fills: Bool, cloud: Bool, _ step: @escaping @MainActor (PictureStep) -> Void) -> PhotoRequest
    @MainActor func video(_ id: String, _ done: @escaping @MainActor (AVPlayerItem?) -> Void) -> PhotoRequest
    @MainActor func livePhoto(_ id: String, pixels: CGSize, _ done: @escaping @MainActor (PHLivePhoto?) -> Void) -> PhotoRequest
    /// A copy of the original in a temporary file, to share it.
    func export(_ id: String) async -> URL?
}
