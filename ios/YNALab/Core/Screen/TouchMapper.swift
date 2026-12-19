import CoreGraphics

/// Converts a touch in the viewer to 0..1 coordinates on the PC picture shown with aspect-fit
/// (and optional zoom/pan). Touches on the black bands return nil.
enum TouchMapper {
    static func fittedRect(imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: (container.width - size.width) / 2, y: (container.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    static func normalized(point: CGPoint, container: CGSize, imageSize: CGSize,
                           zoom: CGFloat = 1, pan: CGSize = .zero) -> CGPoint? {
        let fitted = fittedRect(imageSize: imageSize, in: container)
        guard fitted.width > 0 else { return nil }
        // Undo the zoom (around the container centre) and pan applied to the picture.
        let center = CGPoint(x: container.width / 2, y: container.height / 2)
        let p = CGPoint(x: (point.x - center.x - pan.width) / zoom + center.x,
                        y: (point.y - center.y - pan.height) / zoom + center.y)
        guard fitted.contains(p) else { return nil }
        return CGPoint(x: (p.x - fitted.minX) / fitted.width, y: (p.y - fitted.minY) / fitted.height)
    }
}
