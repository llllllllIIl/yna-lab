import SwiftUI

/// The sizes of text in the app. All of them follow the text size chosen on the iPhone.
enum TextRole {
    /// Name of a section, at the top of its page.
    case title
    /// Title of a hero panel, of a song.
    case heading
    /// Title of a page inside a section, of a sheet, of an empty state.
    case subheading
    /// What Claude says during a call, 19 to 21.
    case speech(CGFloat)
    /// A question from Claude, the name of a month.
    case question
    /// Titles of rows and groups, words of wide keys.
    case strong
    case body
    /// Words of small keys and segments.
    case key
    case secondary
    case note
    /// On pictures.
    case tag
    /// Under the icons of the keys of a call.
    case callKey
    /// Under the icons of the tab bar.
    case label
    /// Large thin digits: times, percentages. Never below 24.
    case numeral(CGFloat)

    fileprivate var size: CGFloat {
        switch self {
        case .title: 34
        case .heading: 22
        case .subheading: 20
        case .question: 18
        case .body, .strong: 17
        case .secondary, .key: 15
        case .note: 14
        case .tag: 13
        case .callKey: 12
        case .label: 11
        case .speech(let size), .numeral(let size): size
        }
    }

    fileprivate var weight: Font.Weight {
        switch self {
        case .title, .heading: .bold
        case .subheading, .speech, .question, .strong, .key, .tag, .callKey, .label: .semibold
        case .body, .secondary, .note: .regular
        case .numeral(let size): size >= 60 ? .thin : size >= 28 ? .light : .regular
        }
    }

    fileprivate var tracking: CGFloat {
        switch self {
        case .title: -0.6
        case .heading: -0.3
        case .numeral(let size): size >= 28 ? -0.02 * size : 0
        default: 0
        }
    }

    fileprivate var relative: Font.TextStyle {
        switch self {
        case .title, .numeral: .largeTitle
        case .heading: .title2
        case .subheading, .speech: .title3
        case .question, .strong: .headline
        case .body: .body
        case .secondary, .key: .subheadline
        case .note: .footnote
        case .tag, .callKey, .label: .caption
        }
    }

    /// Text inside things that cannot grow stops at this size.
    fileprivate var limit: CGFloat {
        switch self {
        case .numeral(let size): size * 1.2
        case .tag: 15
        case .callKey: 14
        case .label: 11
        default: .infinity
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
            .font(.system(size: min(size, role.limit), weight: role.weight))
            .monospacedDigit()
            .tracking(role.tracking)
    }
}

extension View {
    func type(_ role: TextRole) -> some View { modifier(TextRoleModifier(role)) }
}
