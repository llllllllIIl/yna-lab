import SwiftUI

/// Enlarges with two fingers or two touches, like the Photos app. When it is whole, pulling it down tells who shows it.
struct ZoomSurface: UIViewRepresentable {
    enum Pull {
        case moved(CGSize)
        /// Downward speed.
        case ended(CGFloat)
    }

    let image: UIImage
    /// For VoiceOver.
    var name = "Foto"
    let onPull: (Pull) -> Void
    let onTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ZoomView {
        let view = ZoomView()
        view.delegate = context.coordinator
        context.coordinator.attach(to: view)
        view.picture.accessibilityLabel = name
        view.show(image)
        return view
    }

    func updateUIView(_ view: ZoomView, context: Context) {
        context.coordinator.surface = self
        view.show(image)
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var surface: ZoomSurface
        private weak var view: ZoomView?

        init(_ surface: ZoomSurface) { self.surface = surface }

        func attach(to view: ZoomView) {
            self.view = view
            let twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
            twice.numberOfTapsRequired = 2
            let once = UITapGestureRecognizer(target: self, action: #selector(tappedOnce))
            once.require(toFail: twice)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            for gesture in [twice, once, pan] { view.addGestureRecognizer(gesture) }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { view?.picture }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { view?.centre() }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer, let view else { return true }
            let speed = pan.velocity(in: view)
            return view.isWhole && speed.y > abs(speed.x)
        }

        @objc private func tappedOnce() { surface.onTap() }

        @objc private func tappedTwice(_ tap: UITapGestureRecognizer) {
            guard let view else { return }
            if view.isWhole { view.enlarge(at: tap.location(in: view.picture)) } else { view.setZoomScale(view.minimumZoomScale, animated: true) }
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            // Measured on the window: the picture itself moves with the finger.
            let by = pan.translation(in: pan.view?.window)
            switch pan.state {
            case .began, .changed: surface.onPull(.moved(CGSize(width: by.x, height: max(0, by.y))))
            case .ended: surface.onPull(.ended(pan.velocity(in: pan.view?.window).y))
            case .cancelled, .failed: surface.onPull(.ended(0))
            default: break
            }
        }
    }

    final class ZoomView: UIScrollView {
        let picture = UIImageView()
        private var laidOut = CGSize.zero

        var isWhole: Bool { zoomScale <= minimumZoomScale * 1.01 }

        override init(frame: CGRect) {
            super.init(frame: frame)
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            decelerationRate = .fast
            maximumZoomScale = 5
            picture.contentMode = .scaleAspectFit
            picture.isAccessibilityElement = true
            picture.accessibilityTraits = .image
            addSubview(picture)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        func show(_ image: UIImage) {
            guard picture.image !== image else { return }
            picture.image = image
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard laidOut != bounds.size, bounds.width > 0, let image = picture.image else { return }
            laidOut = bounds.size
            zoomScale = 1
            picture.frame = CGRect(origin: .zero, size: CardLayout.whole(image.size, in: bounds.size))
            contentSize = picture.frame.size
            centre()
        }

        func centre() {
            let free = CGSize(width: max(0, bounds.width - picture.frame.width), height: max(0, bounds.height - picture.frame.height))
            contentInset = UIEdgeInsets(top: free.height / 2, left: free.width / 2, bottom: free.height / 2, right: free.width / 2)
        }

        func enlarge(at point: CGPoint) {
            let scale: CGFloat = 2.6
            let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}
