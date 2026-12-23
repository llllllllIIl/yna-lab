import Observation
import UIKit

/// The picture of one photo. It belongs to that photo only and is never used for another one.
@MainActor
@Observable
final class CardMedia {
    enum Quality: Int { case none, small, good }
    enum Problem { case onlyInCloud, unavailable }

    let id: String
    private(set) var image: UIImage?
    private(set) var quality: Quality = .none
    /// While the original comes down from iCloud.
    private(set) var progress: Double?
    private(set) var problem: Problem?
    /// What the picture throws on the night around it.
    private(set) var light: PictureLight?
    /// iOS lets apps delete it. Photos copied from a computer cannot be.
    var canDelete = true
    @ObservationIgnored fileprivate var request: PhotoRequest?
    @ObservationIgnored fileprivate var usesCloud = false

    init(id: String) { self.id = id }

    /// The quality only goes up: a small copy that arrives late, or nothing at all, never replaces a good picture.
    func offer(_ step: PictureStep) {
        switch step {
        case .small(let new): take(new, .small)
        case .good(let new): take(new, .good)
        case .progress(let value): if quality != .good, value < 1 { progress = value }
        case .inCloud:
            progress = nil
            if quality != .good { problem = .onlyInCloud }
        case .missing:
            progress = nil
            if quality != .good { problem = .unavailable }
        }
    }

    private func take(_ new: UIImage, _ level: Quality) {
        guard level.rawValue >= quality.rawValue else { return }
        image = new
        quality = level
        if level == .good {
            progress = nil
            problem = nil
        }
        if light == nil {
            Task { light = await PictureLight.make(from: new) }
        }
    }

    fileprivate func startAgain() {
        request?.cancel()
        request = nil
        problem = nil
        progress = nil
        if quality == .good { quality = .small }
    }
}

/// Keeps ready the pictures of the cards around the one in front, and nothing else.
@MainActor
final class CardPictures {
    private let library: PhotoLibrary
    private var media: [String: CardMedia] = [:]
    /// The largest card of this iPhone, in pixels: no picture is ever asked for smaller than it is seen.
    let box = CardPictures.largest()

    init(_ library: PhotoLibrary) { self.library = library }

    func media(_ id: String) -> CardMedia {
        if let known = media[id] { return known }
        let new = CardMedia(id: id)
        media[id] = new
        return new
    }

    private static func largest() -> CGSize {
        guard let screen = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene }).first?.screen else {
            return CGSize(width: 1224, height: 1872)
        }
        return CGSize(width: ((screen.bounds.width - 32) * screen.scale).rounded(), height: ((screen.bounds.height - 270) * screen.scale).rounded())
    }

    /// - ahead: from the card in front on. The first ones may be downloaded, the others are only taken from the phone.
    /// - behind: the last ones decided, so that undoing is instant.
    func keep(ahead: [String], behind: [String]) {
        let near = Set(ahead).union(behind)
        for (id, old) in media where !near.contains(id) {
            old.request?.cancel()
            media[id] = nil
        }
        for (place, id) in ahead.enumerated() { load(id, cloud: place < 4) }
        for id in behind { load(id, cloud: false) }
    }

    func retry(_ id: String) {
        media[id]?.startAgain()
        load(id, cloud: true)
    }

    /// The photo was edited: the old picture stays until the new one is there.
    func refresh(_ id: String) {
        guard let known = media[id] else { return }
        known.startAgain()
        load(id, cloud: known.usesCloud)
    }

    func drop() {
        media.values.forEach { $0.request?.cancel() }
        media = [:]
    }

    private func load(_ id: String, cloud: Bool) {
        let card = media(id)
        if card.request != nil {
            // Already asked for; ask again only to be allowed to download it.
            guard cloud, !card.usesCloud, card.quality != .good else { return }
            card.request?.cancel()
        } else {
            Task { card.canDelete = await library.canDelete(id) }
        }
        card.usesCloud = cloud
        card.request = library.picture(id, pixels: box, fills: false, cloud: cloud) { [weak card] step in card?.offer(step) }
    }
}
