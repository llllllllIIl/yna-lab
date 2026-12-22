import SwiftUI

/// The sizes of text in the app. All of them follow the text size chosen on the iPhone.
enum TextRole {
    /// Name of a section, at the top of its page.
    case title
    /// Title of a page inside a section, of a panel, of a song.
    case heading
    case subheading
    case body
    case strong
    case secondary
    case note
    case label
    /// Large thin digits: times, percentages. Never below 28.
    case numeral(CGFloat)

    fileprivate var size: CGFloat {
        switch self {
        case .title: 34
        case .heading: 22
        case .subheading: 20
        case .body, .strong: 17
        case .secondary: 15
        case .note: 14
        case .label: 11
        case .numeral(let size): size
        }
    }

    fileprivate var weight: Font.Weight {
        switch self {
        case .title: .bold
        case .heading, .subheading, .strong, .label: .semibold
        case .body, .secondary, .note: .regular
        case .numeral: .light
        }
    }

    fileprivate var tracking: CGFloat {
        switch self {
        case .title: -0.6
        case .heading: -0.25
        case .numeral(let size): -0.02 * size
        default: 0
        }
    }

    fileprivate var relative: Font.TextStyle {
        switch self {
        case .title, .numeral: .largeTitle
        case .heading: .title2
        case .subheading: .title3
        case .body, .strong: .body
        case .secondary: .subheadline
        case .note: .footnote
        case .label: .caption2
        }
    }
}

private struct TextRoleModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let role: TextRole

    init(_ role: TextRole) {
        self.role = role
        _size = ScaledMetric(wrappedValue: role.size, relativeTo: role.relative)
    }

    func body(content: Content) -> some View {
        content
            .font(.system(size: size, weight: role.weight))
            .monospacedDigit()
            .tracking(role.tracking)
    }
}

extension View {
    func type(_ role: TextRole) -> some View { modifier(TextRoleModifier(role)) }
}
