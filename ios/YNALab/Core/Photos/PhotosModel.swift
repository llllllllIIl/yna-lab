import Foundation
import Observation

/// The photo library being tidied: what was kept, what is in the bin, where the user had arrived.
@MainActor
@Observable
final class PhotosModel {
    /// Photos waiting in the bin of the app; nothing is deleted until the user empties it.
    private(set) var binCount = 0

    @ObservationIgnored private let banners: Banners

    init(banners: Banners) { self.banners = banners }

    func becameActive() {}
}
