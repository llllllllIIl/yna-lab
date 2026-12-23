import SwiftUI

/// A photo on the whole screen: it grows from its card, is enlarged with two fingers, and goes back when pulled down.
struct PhotoViewer: View {
    let item: PhotoItem
    /// Where the card is on the screen.
    let place: CGRect
    /// What the card is showing, until the sharp one arrives.
    let image: UIImage?
    let closed: () -> Void
    @Environment(PhotosModel.self) private var photos
    @Environment(Banners.self) private var banners
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sharp: UIImage?
    @State private var isOpen = false
    @State private var pull = CGSize.zero
    @State private var showsKeys = true
    @State private var isPreparing = false
    @State private var shared: SharedFile?

    var body: some View {
        ZStack(alignment: .top) {
            surface.ignoresSafeArea()
            keys
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .task { await sharpen() }
        .onAppear { withAnimation(motion) { isOpen = true } }
        .sheet(item: $shared) { SharePage(file: $0.url).presentationDetents([.medium, .large]) }
    }

    private var surface: some View {
        GeometryReader { space in
            let screen = space.size
            let whole = CardLayout.whole(item.pixels, in: screen)
            let small: CGFloat = place.width > 0 && whole.width > 0 ? min(1, CardLayout.photo(item.pixels, in: place.size).width / whole.width) : 0.9
            let shrink: CGFloat = max(0.6, 1 - pull.height / 1400)
            let lift: CGFloat = place.width > 0 ? place.midY - screen.height / 2 : 0
            let night: Double = isOpen ? max(0.2, 1 - Double(pull.height) / 420) : 0
            ZStack {
                Theme.night.opacity(night)
                if let picture = sharp ?? image {
                    ZoomSurface(image: picture, onPull: pulled, onTap: { showsKeys.toggle() })
                        .scaleEffect(isOpen ? shrink : small)
                        .offset(x: isOpen ? pull.width : 0, y: isOpen ? pull.height : lift)
                        .opacity(isOpen || !reduceMotion ? 1 : 0)
                }
            }
            .frame(width: screen.width, height: screen.height)
        }
    }

    private var keys: some View {
        HStack {
            Button(action: close) { Icon(.close, size: 22).frame(width: 44, height: 44) }
                .buttonStyle(KeyStyle(height: 44, radius: Theme.Radius.icon))
                .accessibilityLabel("Chiudi")
                .accessibilityIdentifier("close-photo")
            Spacer()
            Button(action: share) { Icon(.share, size: 22).foregroundStyle(Theme.light).frame(width: 44, height: 44) }
                .buttonStyle(KeyStyle(height: 44, radius: Theme.Radius.icon, isBusy: isPreparing))
                .accessibilityLabel("Condividi")
        }
        .padding(.horizontal, Theme.margin)
        .opacity(showsKeys && isOpen && pull == .zero ? 1 : 0)
        .animation(.easeOut(duration: 0.18), value: showsKeys)
    }

    private var motion: Animation { reduceMotion ? .easeOut(duration: 0.18) : Theme.Motion.panel }

    private func close() {
        withAnimation(motion, completionCriteria: .logicallyComplete) {
            isOpen = false
            pull = .zero
        } completion: {
            closed()
        }
    }

    private func pulled(_ phase: ZoomSurface.Pull) {
        switch phase {
        case .moved(let by): pull = by
        case .ended(let speed):
            if pull.height > 110 || (pull.height > 20 && speed > 700) { close() } else { withAnimation(Theme.Motion.card) { pull = .zero } }
        }
    }

    /// At most four thousand pixels: enough to look at a detail, not enough to fill the memory.
    private func sharpen() async {
        let longest = min(4000, CGFloat(max(item.pixelWidth, item.pixelHeight)))
        let library = photos.library
        let pictures = AsyncStream<UIImage> { continuation in
            let request = library.picture(item.id, pixels: CGSize(width: longest, height: longest), fills: false, cloud: true) { step in
                switch step {
                case .good(let new):
                    continuation.yield(new)
                    continuation.finish()
                case .inCloud, .missing: continuation.finish()
                case .small, .progress: break
                }
            }
            continuation.onTermination = { _ in request.cancel() }
        }
        for await new in pictures { sharp = new }
    }

    private func share() {
        isPreparing = true
        Task {
            if let file = await photos.library.export(item.id) {
                shared = SharedFile(url: file)
            } else {
                banners.problem("Non riesco a condividerla", "L'originale non si scarica da iCloud. Riprova quando c'è internet.")
            }
            isPreparing = false
        }
    }
}

private struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The page of iOS to send something to another app.
private struct SharePage: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [file], applicationActivities: nil) }
    func updateUIViewController(_ page: UIActivityViewController, context: Context) {}
}

/// Enlarges with two fingers or two touches, like the Photos app. When it is whole, pulling it down tells who shows it.
private struct ZoomSurface: UIViewRepresentable {
    enum Pull {
        case moved(CGSize)
        /// Downward speed.
        case ended(CGFloat)
    }

    let image: UIImage
    let onPull: (Pull) -> Void
    let onTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ZoomView {
        let view = ZoomView()
        view.delegate = context.coordinator
        context.coordinator.attach(to: view)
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
            picture.accessibilityLabel = "Foto"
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
