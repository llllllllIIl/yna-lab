import SwiftUI

/// Small pictures for strips, rows and tiles. The last ones stay in memory.
@MainActor
final class PhotoThumbs {
    private let library: PhotoLibrary
    private let kept = NSCache<NSString, UIImage>()

    init(_ library: PhotoLibrary) {
        self.library = library
        kept.countLimit = 300
    }

    /// First what there is, then better ones. Giving up the task gives up the request.
    func pictures(_ id: String, pixels: CGSize) -> AsyncStream<UIImage> {
        let key = "\(id) \(Int(pixels.width))x\(Int(pixels.height))" as NSString
        return AsyncStream { continuation in
            if let known = kept.object(forKey: key) {
                continuation.yield(known)
                continuation.finish()
                return
            }
            let request = library.picture(id, pixels: pixels, fills: true, cloud: true) { [kept] step in
                switch step {
                case .small(let image): continuation.yield(image)
                case .good(let image):
                    kept.setObject(image, forKey: key)
                    continuation.yield(image)
                    continuation.finish()
                case .progress: break
                case .inCloud, .missing: continuation.finish()
                }
            }
            continuation.onTermination = { _ in request.cancel() }
        }
    }
}

/// A photo cut to fill a box.
struct PhotoThumb: View {
    let id: String
    let size: CGSize
    @Environment(PhotosModel.self) private var photos
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(hex: 0x0D1F48)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .contentShape(Rectangle())
        .task(id: id) {
            for await new in photos.thumbs.pictures(id, pixels: CGSize(width: size.width * scale, height: size.height * scale)) { image = new }
        }
        .accessibilityHidden(true)
    }
}
