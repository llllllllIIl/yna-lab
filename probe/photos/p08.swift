func delete(_ ids: [String]) async -> DeletionResult {
    let options = PHFetchOptions()
    options.includeHiddenAssets = true          // hidden after being trashed here: still exists
    options.includeAllBurstAssets = true
    options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
    var found: [PHAsset] = []
    for start in stride(from: 0, to: ids.count, by: 500) {
        let part = Array(ids[start..<min(start + 500, ids.count)])
        PHAsset.fetchAssets(withLocalIdentifiers: part, options: options).enumerateObjects { a, _, _ in found.append(a) }
    }
    let missing = Set(ids).subtracting(found.map(\.localIdentifier))
    let allowed = found.filter { $0.canPerform(.delete) }
    let refused = Set(found.filter { !$0.canPerform(.delete) }.map(\.localIdentifier))
    guard !allowed.isEmpty else { return .done(removed: missing, refused: refused) }

    let answer: DeletionResult? = await withCheckedContinuation { continuation in
        let once = Once(continuation)                                   // lock + optional continuation
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.deleteAssets(allowed as NSArray)
        }, completionHandler: { ok, error in
            if ok { once.resume(nil) }
            else if (error as? PHPhotosError)?.code == .userCancelled { once.resume(.cancelled) }
            else { once.resume(.failed(error?.localizedDescription ?? "")) }
        })
        ActiveTimeWatchdog.run(seconds: 20) { once.resume(.notResponding) }  // counts only while the app is .active
    }
    if let answer { return answer }
    return .done(removed: missing.union(allowed.map(\.localIdentifier)), refused: refused)
}
