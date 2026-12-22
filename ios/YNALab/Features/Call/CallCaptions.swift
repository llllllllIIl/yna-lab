import SwiftUI

/// The last words of the user and what Claude is saying, two lines at a time. What the voice has already said is brighter.
struct CallCaptions: View {
    let scene: CallScene
    /// Of Claude's words.
    let size: CGFloat
    let width: CGFloat
    var showsHeard = true
    /// Opens the whole conversation.
    let open: () -> Void

    @State private var pager = CaptionPager()
    @ScaledMetric(relativeTo: .title3) private var scale: CGFloat = 1

    /// Height of two lines, for who shares out the space.
    static func height(_ size: CGFloat, scale: CGFloat) -> CGFloat { (size * scale * 2.56).rounded(.up) }

    var body: some View {
        let page = pager.page(of: scene.caption, spoken: scene.spoken, width: width, size: size * scale)
        Button(action: open) {
            VStack(spacing: 4) {
                if showsHeard, !scene.heard.isEmpty {
                    Text(scene.heard)
                        .type(.secondary).foregroundStyle(Theme.text2)
                        .lineLimit(1).truncationMode(.head)
                        .transition(.opacity)
                }
                ZStack(alignment: .top) {
                    Text("\(Text(page.said).foregroundStyle(Theme.text))\(Text(page.coming).foregroundStyle(Theme.text2))")
                        .type(.speech(size))
                        .lineSpacing(size * 0.08)
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .id("\(scene.caption)\(page.index)")
                        .transition(.opacity)
                }
            }
            .multilineTextAlignment(.center)
            .frame(width: width)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!scene.lines.isEmpty)
        .animation(.easeOut(duration: 0.18), value: scene.caption)
        .animation(.easeOut(duration: 0.18), value: page.index)
        .accessibilityElement()
        .accessibilityLabel(words)
        .accessibilityHint(scene.lines.isEmpty ? "" : "Apre tutta la conversazione")
        .accessibilityAddTraits(.isButton)
        .accessibilityHidden(scene.heard.isEmpty && scene.caption.isEmpty)
        .accessibilityAction(.default, open)
    }

    private var words: String {
        [scene.heard.isEmpty ? nil : "Tu: \(scene.heard)", scene.caption.isEmpty ? nil : "Claude: \(scene.caption)"]
            .compactMap(\.self).joined(separator: ". ")
    }
}
