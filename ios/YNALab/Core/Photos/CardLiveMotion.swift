import Observation
import Photos

/// The Live Photo of the card in front, only while it plays after having been held.
@MainActor
@Observable
final class CardLiveMotion {
    private(set) var id: String?
    private(set) var photo: PHLivePhoto?
    @ObservationIgnored private let library: PhotoLibrary
    @ObservationIgnored private var request: PhotoRequest?

    init(_ library: PhotoLibrary) { self.library = library }

    func play(_ id: String, pixels: CGSize) {
        guard self.id != id else { return }
        stop()
        self.id = id
        Haptics.soft()
        request = library.livePhoto(id, pixels: pixels) { [weak self] photo in
            guard let self, self.id == id else { return }
            if let photo { self.photo = photo } else { self.stop() }
        }
    }

    func stop() {
        request?.cancel()
        request = nil
        id = nil
        photo = nil
    }
}
