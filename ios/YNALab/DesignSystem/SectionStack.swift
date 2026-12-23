import SwiftUI

/// The NavigationStack of a section. SwiftUI does not hide what is inside one from VoiceOver when the section is covered: UIKit does.
struct SectionStack<Page: Hashable, Content: View>: View {
    @Binding var path: [Page]
    @ViewBuilder let content: Content
    @Environment(\.isInFront) private var isInFront
    @State private var veil = Veil()

    var body: some View {
        NavigationStack(path: $path) {
            content.background { StackFinder(veil: veil).accessibilityHidden(true) }
        }
        .onChange(of: isInFront, initial: true) { _, isInFront in veil.isDown = !isInFront }
    }
}

@MainActor
private final class Veil {
    weak var stack: UIView? { didSet { apply() } }
    var isDown = false { didSet { apply() } }

    private func apply() { stack?.accessibilityElementsHidden = isDown }
}

/// Finds the navigation controller around the first page.
private struct StackFinder: UIViewRepresentable {
    let veil: Veil

    final class Finder: UIView {
        var veil: Veil?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var place: UIResponder? = self
            while let here = place, !(here is UINavigationController) { place = here.next }
            veil?.stack = (place as? UINavigationController)?.view
        }
    }

    func makeUIView(context: Context) -> Finder {
        let finder = Finder()
        finder.isUserInteractionEnabled = false
        finder.veil = veil
        return finder
    }

    func updateUIView(_ finder: Finder, context: Context) {}
}
