import SwiftUI

extension View {
    /// The frame of a group. `live`: something in it is happening now.
    func panel(live: Bool = false, tone: Tone = .blue, padding: CGFloat = 0) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
        let edge = tone == .violet ? Theme.violet : tone == .red ? Theme.red : Theme.liveEdge
        return self
            .padding(padding)
            .background { shape.fill(LinearGradient(colors: [Theme.panelTop, Theme.panelBottom], startPoint: .top, endPoint: .bottom)) }
            .overlay { shape.strokeBorder(live ? edge : Theme.edge, lineWidth: 1) }
            .shadow(color: live ? edge.opacity(0.22) : .clear, radius: 11)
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
                Text(title).type(.body).foregroundStyle(Theme.text)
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
            Icon(.next, size: 18).foregroundStyle(Theme.text3)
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
            context.index(Path { $0.move(to: CGPoint(x: size.width / 2, y: 2)); $0.addLine(to: CGPoint(x: size.width / 2, y: size.height - 2)) },
                          width: 3, tone: tone)
        }
        .frame(width: 4)
        .accessibilityHidden(true)
    }
}

/// A small lamp: lit when connected.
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
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).type(.note).fontWeight(.semibold).foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.night.opacity(0.82)) }
    }
}
