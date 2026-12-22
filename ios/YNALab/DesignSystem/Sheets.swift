import SwiftUI

/// What rises from the bottom to choose or to confirm something: as high as its content.
/// Use it as the root of `.sheet`.
struct SheetPage<Content: View>: View {
    let title: String
    var text: String?
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 320
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ title: String, text: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.text = text
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x3A5FA5)).frame(width: 36, height: 4)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).type(.subheading).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                    if let text { Text(text).type(.secondary).foregroundStyle(Theme.text2) }
                }
                content
            }
            .padding(16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents(typeSize.isAccessibilitySize ? [.height(height), .large] : [.height(height)])
        .presentationBackground { SheetBackground() }
        .presentationCornerRadius(Theme.Radius.sheet)
        .presentationDragIndicator(.hidden)
    }
}

/// The surface of a sheet, also for the ones that scroll on the whole screen.
struct SheetBackground: View {
    var body: some View {
        UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.sheet, topTrailingRadius: Theme.Radius.sheet, style: .continuous)
            .fill(Theme.sheet)
            .strokeBorder(Theme.keyEdge, lineWidth: 1)
            .ignoresSafeArea()
    }
}
