import SwiftUI

/// The texts of Claude already divided into pieces: reading one again costs nothing.
@MainActor
enum ChatTexts {
    private final class Box { let text: ChatText; init(_ text: ChatText) { self.text = text } }
    private static let known = NSCache<NSString, Box>()

    static func text(of message: ChatMessage) -> ChatText {
        let key = "\(message.id) \(message.text.count)" as NSString
        if let box = known.object(forKey: key) { return box.text }
        let text = ChatText(message.text)
        known.setObject(Box(text), forKey: key)
        return text
    }
}

/// What Claude wrote, easy to read: paragraphs, lists, code, tables. Long texts are folded.
struct ChatBody: View {
    let text: ChatText
    @State private var isWhole = false

    /// Letters shown before the fold.
    private static let fold = 2200

    var body: some View {
        let head = isWhole ? nil : text.head(Self.fold)
        let blocks = head ?? text.blocks
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { place, block in
                BlockView(block: block).padding(.top, place == 0 ? 0 : space(before: block, after: blocks[place - 1]))
            }
            if head != nil {
                Button { isWhole = true } label: { Text("Continua a leggere").type(.key).foregroundStyle(Theme.light).frame(minHeight: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
            }
        }
        .textSelection(.enabled)
    }

    private func space(before block: ChatText.Block, after last: ChatText.Block) -> CGFloat {
        switch (last, block) {
        case (.item, .item): 6
        case (_, .heading): 20
        case (.heading, _): 6
        default: 12
        }
    }
}

private struct BlockView: View {
    let block: ChatText.Block

    var body: some View {
        switch block {
        case .paragraph(let text): words(text)
        case .heading(let text): words(text, .question).accessibilityAddTraits(.isHeader)
        case .item(let level, let mark, let text):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(mark).type(.body).foregroundStyle(Theme.light).frame(minWidth: 14, alignment: .trailing)
                words(text)
            }
            .padding(.leading, CGFloat(level) * 20)
        case .code(let text): CodeBox(text: text)
        case .table(let rows): TableBox(rows: rows)
        case .quote(let text):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1).fill(Theme.keyEdge).frame(width: 2)
                words(text, color: Theme.text2)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .rule: Hairline().padding(.vertical, 6)
        }
    }

    private func words(_ text: AttributedString, _ role: TextRole = .body, color: Color = Theme.text) -> some View {
        Text(Self.lit(text)).type(role).foregroundStyle(color).lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func lit(_ text: AttributedString) -> AttributedString {
        var text = text
        for run in text.runs {
            if run.link != nil {
                text[run.range].foregroundColor = Theme.light
                text[run.range].underlineStyle = .single
            } else if run.inlinePresentationIntent?.contains(.code) ?? false {
                text[run.range].foregroundColor = Color(hex: 0xA8DDFF)
            }
        }
        return text
    }
}

private struct CodeBox: View {
    let text: String
    @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 13

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous)
        ScrollView(.horizontal, showsIndicators: false) {
            Text(text).font(.system(size: size, design: .monospaced)).foregroundStyle(Theme.textOnLight)
                .fixedSize()
                .padding(12)
        }
        .background { shape.fill(Theme.deep) }
        .overlay { shape.strokeBorder(Theme.edge, lineWidth: 1) }
        .clipShape(shape)
    }
}

/// Columns as wide as their words, up to a point; wide tables scroll by themselves.
private struct TableBox: View {
    let rows: [[AttributedString]]
    @ScaledMetric(relativeTo: .footnote) private var letter: CGFloat = 7.6

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous)
        let widths = (rows.first ?? []).indices.map { column in
            min(230, max(44, CGFloat(rows.map { $0[column].characters.count }.max() ?? 0) * letter + 8))
        }
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { place, row in
                    if place > 0 { Hairline() }
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                            Text(BlockView.lit(cell)).type(place == 0 ? .tag : .note)
                                .foregroundStyle(place == 0 ? Theme.text2 : Theme.text)
                                .frame(width: widths[column], alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
            .padding(.horizontal, 12)
            .fixedSize(horizontal: true, vertical: false)
        }
        .background { shape.fill(Theme.deep) }
        .overlay { shape.strokeBorder(Theme.edge, lineWidth: 1) }
        .clipShape(shape)
    }
}
