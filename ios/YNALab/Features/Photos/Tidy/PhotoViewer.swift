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
