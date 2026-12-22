import SwiftUI

private struct PanelFrame: ViewModifier {
    let isLive: Bool
    let tone: Tone
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
        let edge = tone == .violet ? Theme.violet : tone == .red ? Theme.red : Theme.liveEdge
        let isSolid = reduceTransparency || contrast == .increased
        content
            .background {
                shape.fill(LinearGradient(colors: isSolid ? [Theme.panelSolid, Theme.panelSolid] : [Theme.panelTop, Theme.panelBottom],
                                          startPoint: .top, endPoint: .bottom))
            }
            .overlay { shape.strokeBorder(isLive ? edge : Theme.edge, lineWidth: 1) }
            .shadow(color: isLive ? edge.opacity(0.22) : .clear, radius: 11)
    }
}

extension View {
    /// The frame of a group. `live`: something in it is happening now or wants a decision.
    func panel(live: Bool = false, tone: Tone = .blue, padding: CGFloat = 0) -> some View {
        self.padding(padding).modifier(PanelFrame(isLive: live, tone: tone))
    }
}

/// Rows of a panel separated by hairlines. Every child is a row.
struct RowGroup<Content: View>: View {
    var live = false
    /// Where the hairlines begin: 50 leaves room for the icons.
    var inset: CGFloat = 50
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Hairline().padding(.leading, inset) }
                    row
                }
            }
        }
        .panel(live: live)
    }
}

/// One row: icon, title, an optional second line, and something at the end.
struct Row<Trailing: View>: View {
    var glyph: Glyph?
    let title: String
    var detail: String?
    var tint: Color = Theme.light
    @ViewBuilder let trailing: Trailing

    init(_ title: String, glyph: Glyph? = nil, detail: String? = nil, tint: Color = Theme.light, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.glyph = glyph
        self.detail = detail
        self.tint = tint
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            if let glyph { Icon(glyph).foregroundStyle(tint) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(.strong).foregroundStyle(Theme.text)
                if let detail { Text(detail).type(.note).foregroundStyle(Theme.text2) }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

extension Row where Trailing == EmptyView {
    init(_ title: String, glyph: Glyph? = nil, detail: String? = nil, tint: Color = Theme.light) {
        self.init(title, glyph: glyph, detail: detail, tint: tint) { EmptyView() }
    }
}

/// The end of a row that opens a page: its value and an arrow.
struct RowArrow: View {
    var value: String?

    var body: some View {
        HStack(spacing: 6) {
            if let value { Text(value).type(.secondary).foregroundStyle(Theme.text2).lineLimit(1) }
            Icon(.next, size: 17).foregroundStyle(Theme.text2)
        }
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.hairline).frame(height: 1) }
}

/// The title of a group of rows, with something short at the end.
struct SectionTitle: View {
    let title: String
    var detail: String?
    var isLive = false

    init(_ title: String, detail: String? = nil, isLive: Bool = false) {
        self.title = title
        self.detail = detail
        self.isLive = isLive
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).type(.strong).foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            if let detail { Text(detail).type(.secondary).foregroundStyle(isLive ? Theme.light : Theme.text2) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The vertical light at the side of something that wants attention.
struct AttentionMark: View {
    var tone: Tone = .blue

    var body: some View {
        LightCanvas { context, size in
            context.index(Path { path in
                path.move(to: CGPoint(x: size.width / 2, y: 2))
                path.addLine(to: CGPoint(x: size.width / 2, y: size.height - 2))
            }, width: 2.8, tone: tone)
        }
        .frame(width: 4)
        .accessibilityHidden(true)
    }
}

/// A small lamp: connected, to read, a problem.
struct Lamp: View {
    var tone: Tone = .blue
    var isOn = true

    var body: some View {
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(isOn ? (tone == .blue ? Color(hex: 0x8FDCFF) : tone.body) : Theme.tick)
            .frame(width: 8, height: 8)
            .shadow(color: isOn ? tone.body.opacity(0.8) : .clear, radius: 4)
            .accessibilityHidden(true)
    }
}

/// A few words on a picture.
struct Tag: View {
    let text: String
    var glyph: Glyph?
    var isLit = false

    init(_ text: String, _ glyph: Glyph? = nil, isLit: Bool = false) {
        self.text = text
        self.glyph = glyph
        self.isLit = isLit
    }

    var body: some View {
        HStack(spacing: 4) {
            if let glyph { Icon(glyph, size: 14) }
            Text(text).type(.tag)
        }
        .foregroundStyle(isLit ? Theme.ink : .white)
        .padding(.horizontal, 6)
        .frame(minHeight: 22)
        .background { RoundedRectangle(cornerRadius: Theme.Radius.tag, style: .continuous).fill(isLit ? Color(hex: 0x43BEFF) : Color(hex: 0x020614, opacity: 0.82)) }
    }
}
