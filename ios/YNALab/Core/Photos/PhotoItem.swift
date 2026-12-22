import CoreGraphics
import Foundation

/// One photo or video of the library, without anything of PhotoKit.
struct PhotoItem: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable { case photo, live, video }

    let id: String
    var date: Date?
    var kind: Kind = .photo
    var pixelWidth: Int
    var pixelHeight: Int
    var duration: TimeInterval = 0
    var isScreenshot = false
    var isFavorite = false
    /// Moves when the photo is edited.
    var modified: Date?

    var pixels: CGSize { CGSize(width: pixelWidth, height: pixelHeight) }
    var isVideo: Bool { kind == .video }
}

/// How large a card is. It is known from the measures of the photo, before any picture arrives:
/// a picture that comes later can never move or enlarge the card.
enum CardLayout {
    /// Panoramas and long screenshots stay whole inside a card at least this large.
    static let shortest: CGFloat = 160

    static func photo(_ pixels: CGSize, in area: CGSize) -> CGSize {
        guard pixels.width > 0, pixels.height > 0 else { return fit(CGSize(width: 3, height: 4), in: area, limit: .infinity) }
        return fit(pixels, in: area, limit: 1)
    }

    /// As large as the screen allows, also when it has few pixels.
    static func whole(_ pixels: CGSize, in area: CGSize) -> CGSize {
        guard pixels.width > 0, pixels.height > 0 else { return area }
        return fit(pixels, in: area, limit: .infinity)
    }

    static func card(_ pixels: CGSize, in area: CGSize) -> CGSize {
        let photo = photo(pixels, in: area)
        return CGSize(width: max(photo.width, min(shortest, area.width)), height: max(photo.height, min(shortest, area.height)))
    }

    /// `limit`: points for each pixel, so that a stamp-sized picture is not blown up.
    private static func fit(_ size: CGSize, in area: CGSize, limit: CGFloat) -> CGSize {
        let scale = min(area.width / size.width, area.height / size.height, limit)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}
