import AVFoundation
@preconcurrency import Photos
import UIKit

/// The photo library of the iPhone. PhotoKit answers from its own threads: nothing here belongs to the main actor.
final class PhotoKitLibrary: NSObject, PhotoLibrary, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.ynalab.photos.library", qos: .userInitiated)
    private let images = PHCachingImageManager()
    // Touched only on `queue`.
    private var fetched: PHFetchResult<PHAsset>?
    private var assets: [String: PHAsset] = [:]
    private var listeners: [UUID: AsyncStream<LibraryChange>.Continuation] = [:]
    private var isObserving = false

    // MARK: Permission

    func access() -> PhotoAccess { Self.access(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    func askAccess() async -> PhotoAccess { Self.access(await PHPhotoLibrary.requestAuthorization(for: .readWrite)) }

    private static func access(_ status: PHAuthorizationStatus) -> PhotoAccess {
        switch status {
        case .authorized: .full
        case .limited: .limited
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    // MARK: Reading

    func read(_ progress: @escaping @Sendable (Int, Int) -> Void) async -> [PhotoItem] {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let options = PHFetchOptions()
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                let result = PHAsset.fetchAssets(with: options)
                let total = result.count
                var items: [PhotoItem] = []
                items.reserveCapacity(total)
                result.enumerateObjects { asset, index, _ in
                    items.append(Self.item(asset))
                    if index % 400 == 399 { progress(index + 1, total) }
                }
                fetched = result
                assets = [:]
                if !isObserving {
                    isObserving = true
                    PHPhotoLibrary.shared().register(self)
                }
                continuation.resume(returning: items)
            }
        }
    }

    private static func item(_ asset: PHAsset) -> PhotoItem {
        PhotoItem(id: asset.localIdentifier, date: asset.creationDate,
                  kind: asset.mediaType == .video ? .video : asset.mediaSubtypes.contains(.photoLive) ? .live : .photo,
                  pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight, duration: asset.duration,
                  isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot), isFavorite: asset.isFavorite, modified: asset.modificationDate)
    }

    func changes() -> AsyncStream<LibraryChange> {
        AsyncStream { continuation in
            let key = UUID()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.listeners[key] = nil }
            }
            queue.async { [self] in listeners[key] = continuation }
        }
    }

    func photoLibraryDidChange(_ change: PHChange) {
        queue.async { [self] in
            guard let old = fetched, let details = change.changeDetails(for: old) else { return }
            fetched = details.fetchResultAfterChanges
            let news: LibraryChange
            if details.hasIncrementalChanges {
                let fresh = details.insertedObjects + details.changedObjects
                for asset in fresh where assets[asset.localIdentifier] != nil { assets[asset.localIdentifier] = asset }
                news = .some(removed: Set(details.removedObjects.map(\.localIdentifier)), updated: fresh.map(Self.item))
            } else {
                news = .everything
            }
            for listener in listeners.values { listener.yield(news) }
        }
    }

    /// Only on `queue`.
    private func asset(_ id: String) -> PHAsset? {
        if let known = assets[id] { return known }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        if assets.count > 400 { assets = [:] }
        assets[id] = asset
        return asset
    }

    private func onQueue<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    // MARK: Sizes

    func sizes(of ids: [String]) async -> [String: Int64] {
        // Slow, a file at a time: not on `queue`, where the pictures wait.
        await Task.detached(priority: .utility) {
            var sizes: [String: Int64] = [:]
            PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, stop in
                if Task.isCancelled { stop.pointee = true }
                sizes[asset.localIdentifier] = Self.bytes(of: asset)
            }
            return sizes
        }.value
    }

    /// Original, edited version and video of a Live Photo: all that a deletion takes away.
    private static func bytes(of asset: PHAsset) -> Int64 {
        PHAssetResource.assetResources(for: asset).reduce(0) { $0 + (number($1, "dataSize") ?? number($1, "fileSize") ?? 0) }
    }

    /// iOS 26 has no public property for the size. Asking for a key that is not there would close the app, hence the check.
    private static func number(_ resource: PHAssetResource, _ key: String) -> Int64? {
        guard resource.responds(to: NSSelectorFromString(key)) else { return nil }
        return (resource.value(forKey: key) as? NSNumber)?.int64Value
    }

    // MARK: Changing

    func canDelete(_ id: String) async -> Bool {
        await onQueue { [self] in self.asset(id)?.canPerform(.delete) ?? false }
    }

    func setFavorite(_ id: String, _ on: Bool) async -> Bool {
        guard let asset = await onQueue({ [self] in self.asset(id) }) else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest(for: asset).isFavorite = on }
            return true
        } catch {
            PhoneLog.warning(.photo, "favourite not set", ["code": String((error as NSError).code)])
            return false
        }
    }

    func delete(_ ids: [String]) async -> DeletionResult {
        let options = PHFetchOptions()
        // Hidden after having been chosen here: it still exists.
        options.includeHiddenAssets = true
        options.includeAllBurstAssets = true
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        var found: [PHAsset] = []
        for start in stride(from: 0, to: ids.count, by: 500) {
            let part = Array(ids[start..<min(start + 500, ids.count)])
            PHAsset.fetchAssets(withLocalIdentifiers: part, options: options).enumerateObjects { asset, _, _ in found.append(asset) }
        }
        let missing = Set(ids).subtracting(found.map(\.localIdentifier))
        let allowed = found.filter { $0.canPerform(.delete) }
        let refused = Set(found.filter { !$0.canPerform(.delete) }.map(\.localIdentifier))
        guard !allowed.isEmpty else { return .done(removed: missing, refused: refused) }

        let problem: DeletionResult? = await withCheckedContinuation { continuation in
            let once = Once(continuation)
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.deleteAssets(allowed as NSArray)
            }, completionHandler: { isDone, error in
                if isDone {
                    once.resume(nil)
                } else if (error as? PHPhotosError)?.code == .userCancelled {
                    once.resume(.cancelled)
                } else {
                    PhoneLog.error(.photo, "deletion failed", ["code": String((error as NSError?)?.code ?? 0), "count": String(allowed.count)])
                    once.resume(.failed)
                }
            })
            // Some versions of iOS never ask and never answer.
            ActiveWatchdog.run(seconds: 45) {
                once.resume(.silent)
            }
        }
        return problem ?? .done(removed: missing.union(allowed.map(\.localIdentifier)), refused: refused)
    }

    // MARK: Pictures

    @MainActor
    func picture(_ id: String, pixels: CGSize, fills: Bool, cloud: Bool, _ step: @escaping @MainActor (PictureStep) -> Void) -> PhotoRequest {
        let request = ManagedRequest(images)
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = cloud
        if cloud {
            options.progressHandler = { value, _, _, _ in
                DispatchQueue.main.async { if !request.isCancelled { step(.progress(value)) } }
            }
        }
        queue.async { [self] in
            guard !request.isCancelled else { return }
            guard let asset = self.asset(id) else {
                DispatchQueue.main.async { step(.missing) }
                return
            }
            // The answer may come twice, also before this call returns.
            request.id = images.requestImage(for: asset, targetSize: pixels, contentMode: fills ? .aspectFill : .aspectFit, options: options) { image, info in
                guard !request.isCancelled else { return }
                let isSmall = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
                let isInCloud = (info?[PHImageResultIsInCloudKey] as? NSNumber)?.boolValue ?? false
                guard let image else {
                    if !isSmall { DispatchQueue.main.async { step(isInCloud ? .inCloud : .missing) } }
                    return
                }
                // Decoded here and not while the card moves.
                DispatchQueue.global(qos: .userInitiated).async {
                    let ready = image.preparingForDisplay() ?? image
                    DispatchQueue.main.async { if !request.isCancelled { step(isSmall ? .small(ready) : .good(ready)) } }
                }
            }
        }
        return request
    }

    @MainActor
    func video(_ id: String, _ done: @escaping @MainActor (AVPlayerItem?) -> Void) -> PhotoRequest {
        let request = ManagedRequest(images)
        let options = PHVideoRequestOptions()
        options.deliveryMode = .automatic
        options.isNetworkAccessAllowed = true
        queue.async { [self] in
            guard !request.isCancelled, let asset = self.asset(id) else { return }
            request.id = images.requestPlayerItem(forVideo: asset, options: options) { item, _ in
                DispatchQueue.main.async { if !request.isCancelled { done(item) } }
            }
        }
        return request
    }

    @MainActor
    func livePhoto(_ id: String, pixels: CGSize, _ done: @escaping @MainActor (PHLivePhoto?) -> Void) -> PhotoRequest {
        let request = ManagedRequest(images)
        let options = PHLivePhotoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        queue.async { [self] in
            guard !request.isCancelled, let asset = self.asset(id) else { return }
            request.id = images.requestLivePhoto(for: asset, targetSize: pixels, contentMode: .aspectFit, options: options) { photo, _ in
                DispatchQueue.main.async { if !request.isCancelled { done(photo) } }
            }
        }
        return request
    }

    func export(_ id: String) async -> URL? {
        guard let asset = await onQueue({ [self] in self.asset(id) }) else { return nil }
        let resources = PHAssetResource.assetResources(for: asset)
        // The edited version when there is one, as the user sees it.
        let wanted: [PHAssetResourceType] = asset.mediaType == .video ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
        guard let resource = wanted.lazy.compactMap({ type in resources.first { $0.type == type } }).first else { return nil }
        let folder = URL.temporaryDirectory.appending(path: "condividi", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: resource.originalFilename)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        do {
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: file, options: options)
            return file
        } catch {
            return nil
        }
    }
}

/// A request to the image manager. It may be given up before the manager has even seen it.
private final class ManagedRequest: PhotoRequest, @unchecked Sendable {
    private let manager: PHImageManager
    private let lock = NSLock()
    private var cancelled = false
    private var number = PHInvalidImageRequestID

    init(_ manager: PHImageManager) { self.manager = manager }

    var isCancelled: Bool { lock.withLock { cancelled } }

    var id: PHImageRequestID {
        get { lock.withLock { number } }
        set {
            let late = lock.withLock {
                number = newValue
                return cancelled
            }
            if late { manager.cancelImageRequest(newValue) }
        }
    }

    func cancel() {
        let known = lock.withLock {
            cancelled = true
            return number
        }
        if known != PHInvalidImageRequestID { manager.cancelImageRequest(known) }
    }
}

/// Answers a continuation once, whoever comes first.
final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) { self.continuation = continuation }

    func resume(_ value: T) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: value)
    }
}

/// Counts only the seconds in which the user could touch the app: while iOS shows its question the app is not active.
enum ActiveWatchdog {
    static func run(seconds: Int, _ fire: @escaping @Sendable () -> Void) {
        Task { @MainActor in
            var active = 0
            while active < seconds {
                try? await Task.sleep(for: .seconds(1))
                if UIApplication.shared.applicationState == .active { active += 1 }
            }
            fire()
        }
    }
}
