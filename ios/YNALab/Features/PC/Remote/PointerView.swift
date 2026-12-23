import UIKit

/// The PC's pointer, drawn by the phone where the finger puts it: it does not wait for the network.
final class PointerView: UIView {
    private let outline = CAShapeLayer()
    private let body = CAShapeLayer()
    private let picture = CALayer()
    private var shape: PointerShape?
    private var look = PointerShape.Look.arrow
    /// Height of the arrow in points.
    private var size: CGFloat = 0

    /// The arrow in a box 17 wide and 25 high; it points with its top left corner.
    private static let arrow: [CGPoint] = [(0, 0), (0, 20.4), (4.9, 16), (8, 23.6), (11.6, 22.1), (8.5, 14.7), (15, 14.7)].map { CGPoint(x: $0.0, y: $0.1) }

    override init(frame: CGRect) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        for line in [outline, body] {
            line.lineJoin = .round
            line.lineCap = .round
            layer.addSublayer(line)
        }
        picture.contentsGravity = .resize
        layer.addSublayer(picture)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.45
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ shape: PointerShape) {
        guard shape != self.shape else { return }
        self.shape = shape
        look = shape.look
        draw()
    }

    /// - point: where it points, in the view that holds it.
    func place(at point: CGPoint, height: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        center = point
        if abs(height - size) > 0.5 {
            size = height
            draw()
        }
        CATransaction.commit()
    }

    private func draw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let unit = size / 24
        let dark = UIColor(red: 0.01, green: 0.03, blue: 0.1, alpha: 1).cgColor
        picture.isHidden = look != .other
        outline.isHidden = look == .other
        body.isHidden = look == .other
        switch look {
        case .arrow:
            let path = CGMutablePath()
            path.addLines(between: Self.arrow.map { CGPoint(x: $0.x * unit, y: $0.y * unit) })
            path.closeSubpath()
            set(outline, path, fill: dark, stroke: dark, width: 3.4 * unit)
            set(body, path, fill: UIColor.white.cgColor, stroke: nil, width: 0)
        case .bar:
            let half = 9 * unit, foot = 3 * unit
            let path = CGMutablePath()
            for y in [-half, half] {
                path.move(to: CGPoint(x: -foot, y: y))
                path.addLine(to: CGPoint(x: foot, y: y))
            }
            path.move(to: CGPoint(x: 0, y: -half))
            path.addLine(to: CGPoint(x: 0, y: half))
            set(outline, path, fill: nil, stroke: dark, width: 4 * unit)
            set(body, path, fill: nil, stroke: UIColor.white.cgColor, width: 1.7 * unit)
        case .other:
            guard let shape else { return }
            // An arrow of Windows is 19 of its 32 pixels high.
            let pixel = size / 19 * 32 / CGFloat(max(shape.height, 1))
            picture.contents = shape.image
            picture.frame = CGRect(x: -CGFloat(shape.hotX) * pixel, y: -CGFloat(shape.hotY) * pixel,
                                   width: CGFloat(shape.width) * pixel, height: CGFloat(shape.height) * pixel)
        }
    }

    private func set(_ line: CAShapeLayer, _ path: CGPath, fill: CGColor?, stroke: CGColor?, width: CGFloat) {
        line.path = path
        line.fillColor = fill
        line.strokeColor = stroke
        line.lineWidth = width
    }

    /// A click: one ring that opens and goes away.
    func ring() {
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -22, y: -22, width: 44, height: 44), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = UIColor(red: 0.42, green: 0.8, blue: 1, alpha: 1).cgColor
        ring.lineWidth = 2
        ring.opacity = 0
        layer.insertSublayer(ring, at: 0)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.05
        grow.toValue = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0.1
        let both = CAAnimationGroup()
        both.animations = UIAccessibility.isReduceMotionEnabled ? [fade] : [grow, fade]
        both.duration = 0.18
        both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(both, forKey: nil)
        CATransaction.commit()
    }
}

extension PointerShape {
    var image: CGImage? {
        guard let data = CGDataProvider(data: rgba as CFData), let colors = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: colors,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
