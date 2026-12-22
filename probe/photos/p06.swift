@MainActor
@Observable
final class CardMedia {                                // one per item, never reused
    enum Quality: Int { case none, preview, full }
    enum Problem: Equatable { case needsNetwork, unavailable }
    fileprivate(set) var image: UIImage?
    fileprivate(set) var quality: Quality = .none
    fileprivate(set) var cloudProgress: Double?
    fileprivate(set) var problem: Problem?

    /// Quality only goes up: a late thumbnail or a nil can never replace a good image.
    func offer(_ new: UIImage?, _ q: Quality) {
        guard let new, q.rawValue >= quality.rawValue else { return }
        image = new; quality = q; problem = nil
        if q == .full { cloudProgress = nil }
    }
}

@MainActor
final class PhotoPipeline {
    @MainActor private final class Job { var request = PHInvalidImageRequestID; let media = CardMedia(); var usesNetwork = false }
    private let manager = PHCachingImageManager()
    private var jobs: [String: Job] = [:]
    private var assets: [String: PHAsset] = [:]
    private var pixels = CGSize(width: 1206, height: 1800)      // card points * screen scale, set by the view

    private static let localOnly: PHImageRequestOptions = {
        let o = PHImageRequestOptions()
        o.deliveryMode = .opportunistic; o.resizeMode = .fast; o.isNetworkAccessAllowed = false
        return o
    }()

    private static func withNetwork(_ progress: @escaping @Sendable (Double) -> Void) -> PHImageRequestOptions {
        let o = PHImageRequestOptions()
        o.deliveryMode = .opportunistic; o.resizeMode = .fast; o.isNetworkAccessAllowed = true
        o.progressHandler = { value, _, _, _ in progress(value) }      // arbitrary queue
        return o
    }

    func media(for id: String) -> CardMedia { entry(id).media }
    private func entry(_ id: String) -> Job {
        if let known = jobs[id] { return known }
        let new = Job(); jobs[id] = new
        return new
    }

    private func load(_ id: String, network: Bool) {
        guard let asset = assets[id] else { return }
        let job = entry(id)
        guard job.request == PHInvalidImageRequestID || (network && !job.usesNetwork) else { return }
        if job.request != PHInvalidImageRequestID { manager.cancelImageRequest(job.request) }
        job.usesNetwork = network
        let options = network ? Self.withNetwork { [weak job] p in Self.onMain { job?.media.cloudProgress = p } } : Self.localOnly
        job.request = manager.requestImage(for: asset, targetSize: pixels, contentMode: .aspectFit, options: options) { [weak self, weak job] image, info in
            let degraded = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
            let inCloud = (info?[PHImageResultIsInCloudKey] as? NSNumber)?.boolValue ?? false
            Self.onMain { self?.received(image, degraded: degraded, inCloud: inCloud, id: id, job: job) }
        }
    }

    private func received(_ image: UIImage?, degraded: Bool, inCloud: Bool, id: String, job: Job?) {
        guard let job, jobs[id] === job else { return }       // left the window meanwhile
        if degraded { job.media.offer(image, .preview); return }
        guard let image else {
            job.media.problem = inCloud ? .needsNetwork : .unavailable
            return
        }
        Task { [weak self] in
            let ready = await image.byPreparingForDisplay() ?? image
            guard self?.jobs[id] === job else { return }
            job.media.offer(ready, .full)
        }
    }

    nonisolated private static func onMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated { work() } } else { DispatchQueue.main.async { work() } }
    }
}
