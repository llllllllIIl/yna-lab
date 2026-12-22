import CoreGraphics

/// Which part of the monitor is on the phone. `content` and `center` are pixels of the PC, `container` is points.
struct Viewport: Equatable {
    private(set) var container = CGSize.zero
    private(set) var content = CGSize.zero
    /// 1 shows the whole monitor.
    private(set) var zoom: CGFloat = 1
    /// The pixel in the middle of the container.
    private(set) var center = CGPoint.zero

    /// Points for one pixel: larger than this is only blur.
    static let largestScale: CGFloat = 2.5

    var isReady: Bool { container.width > 0 && container.height > 0 && content.width > 0 && content.height > 0 }
    var fit: CGFloat { isReady ? min(container.width / content.width, container.height / content.height) : 1 }
    var scale: CGFloat { fit * zoom }
    var largestZoom: CGFloat { max(1, Self.largestScale / fit) }
    var isZoomed: Bool { zoom > 1.001 }

    /// Where the whole monitor lies, in the container.
    var frame: CGRect {
        CGRect(x: container.width / 2 - center.x * scale, y: container.height / 2 - center.y * scale,
               width: content.width * scale, height: content.height * scale)
    }

    func pixel(at point: CGPoint) -> CGPoint {
        CGPoint(x: center.x + (point.x - container.width / 2) / scale, y: center.y + (point.y - container.height / 2) / scale)
    }

    func point(of pixel: CGPoint) -> CGPoint {
        CGPoint(x: container.width / 2 + (pixel.x - center.x) * scale, y: container.height / 2 + (pixel.y - center.y) * scale)
    }

    /// The keyboard only takes height: the picture keeps its size and is cut, so that what one writes stays readable.
    /// Turning the phone changes the width: the enlargement stays, counted from "the whole monitor".
    mutating func resize(to size: CGSize) {
        guard size != container else { return }
        let before = isReady ? (scale: scale, width: container.width) : nil
        container = size
        if let before, isReady, before.width == size.width { zoom = before.scale / fit }
        settle()
    }

    /// Another monitor, or another resolution.
    mutating func show(_ size: CGSize) {
        guard size != content else { return }
        content = size
        zoom = 1
        center = CGPoint(x: size.width / 2, y: size.height / 2)
        settle()
    }

    /// The pixel under the fingers stays under the fingers.
    mutating func pinch(_ factor: CGFloat, around point: CGPoint) {
        guard isReady, factor.isFinite, factor > 0 else { return }
        let anchor = pixel(at: point)
        zoom = min(max(zoom * factor, 1), largestZoom)
        center = CGPoint(x: anchor.x - (point.x - container.width / 2) / scale, y: anchor.y - (point.y - container.height / 2) / scale)
        settle()
    }

    mutating func pan(_ distance: CGSize) {
        guard isReady else { return }
        center.x -= distance.width / scale
        center.y -= distance.height / scale
        settle()
    }

    /// When the pointer comes near an edge the picture moves, as a magnifying glass does.
    mutating func follow(_ pointer: CGPoint, margin: CGFloat = 0.22) {
        guard isReady, isZoomed else { return }
        let place = point(of: pointer)
        func push(_ value: CGFloat, _ length: CGFloat) -> CGFloat {
            let edge = length * margin
            return value < edge ? edge - value : value > length - edge ? length - edge - value : 0
        }
        pan(CGSize(width: push(place.x, container.width), height: push(place.y, container.height)))
    }

    /// The same under a finger that points (touch mode): near an edge, and going towards it, the picture comes along
    /// at twice the speed of the finger.
    mutating func lean(_ finger: CGPoint, _ step: CGSize, margin: CGFloat = 0.12) {
        guard isReady, isZoomed else { return }
        func push(_ value: CGFloat, _ step: CGFloat, _ length: CGFloat) -> CGFloat {
            let edge = length * margin
            return (value < edge && step < 0) || (value > length - edge && step > 0) ? -step * 2 : 0
        }
        pan(CGSize(width: push(finger.x, step.width, container.width), height: push(finger.y, step.height, container.height)))
    }

    private mutating func settle() {
        guard isReady else { return }
        zoom = min(max(zoom, 1), largestZoom)
        func inside(_ value: CGFloat, _ length: CGFloat, _ shown: CGFloat) -> CGFloat {
            shown >= length ? length / 2 : min(max(value, shown / 2), length - shown / 2)
        }
        center = CGPoint(x: inside(center.x, content.width, container.width / scale), y: inside(center.y, content.height, container.height / scale))
    }
}
