enum ResourceSize {
    static func bytes(of asset: PHAsset) -> Int64? {
        let total = PHAssetResource.assetResources(for: asset).reduce(Int64(0)) { $0 + (number($1, "dataSize") ?? number($1, "fileSize") ?? 0) }
        return total > 0 ? total : nil
    }
    private static func number(_ r: PHAssetResource, _ key: String) -> Int64? {
        guard r.responds(to: NSSelectorFromString(key)) else { return nil }
        return (r.value(forKey: key) as? NSNumber)?.int64Value
    }
}
