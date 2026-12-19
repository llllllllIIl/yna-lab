import Observation
import Photos
import UIKit

/// PhotoKit side of the photo cleaner: loads the library newest first and deletes the trash in one go
/// (iOS asks for confirmation, and deleted items stay 30 days in "Recently Deleted").
@MainActor
@Observable
final class PhotoSwipeModel {
    enum State: Equatable { case idle, denied, ready, empty }

    private(set) var state: State = .idle
    private(set) var deck = SwipeDeck(ids: [])
    private(set) var currentImage: UIImage?
    private(set) var nextImage: UIImage?
    private(set) var currentAsset: PHAsset?

    @ObservationIgnored private var assets: [String: PHAsset] = [:]
    @ObservationIgnored private let keptKey = "photoSwipeKept"

    func load() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { state = .denied; return }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: options)
        var ids: [String] = []
        var map: [String: PHAsset] = [:]
        result.enumerateObjects { asset, _, _ in
            ids.append(asset.localIdentifier)
            map[asset.localIdentifier] = asset
        }
        assets = map
        let kept = Set(UserDefaults.standard.stringArray(forKey: keptKey) ?? [])
        deck = SwipeDeck(ids: ids, alreadyKept: kept)
        state = deck.current == nil ? .empty : .ready
        await refreshImages()
    }

    func swipe(_ choice: SwipeDeck.Choice) async {
        deck.swipe(choice)
        UserDefaults.standard.set(Array(deck.kept), forKey: keptKey)
        if deck.current == nil { state = .empty }
        await refreshImages()
    }

    func undo() async {
        deck.undo()
        UserDefaults.standard.set(Array(deck.kept), forKey: keptKey)
        state = deck.current == nil ? .empty : .ready
        await refreshImages()
    }

    /// Deletes everything in the trash; iOS shows its own confirmation first.
    func emptyTrash() async -> Bool {
        let toDelete = deck.trash.compactMap { assets[$0] }
        guard !toDelete.isEmpty else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(toDelete as NSArray)
            }
            deck.clearTrash()
            return true
        } catch {
            return false
        }
    }

    var currentIsVideo: Bool { currentAsset?.mediaType == .video }
    var currentDuration: TimeInterval { currentAsset?.duration ?? 0 }
    var currentDate: Date? { currentAsset?.creationDate }

    private func refreshImages() async {
        currentAsset = deck.current.flatMap { assets[$0] }
        currentImage = await image(for: currentAsset)
        nextImage = await image(for: deck.next.flatMap { assets[$0] })
    }

    private func image(for asset: PHAsset?) async -> UIImage? {
        guard let asset else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        return await withCheckedContinuation { c in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 1200, height: 1200),
                                                  contentMode: .aspectFit, options: options) { image, _ in
                c.resume(returning: image)
            }
        }
    }
}
