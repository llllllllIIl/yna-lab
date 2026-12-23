import Foundation

/// A text of Claude divided into the pieces that are drawn differently. Only what makes it easy to read: no HTML, no pictures.
struct ChatText: Equatable, Sendable {
    enum Block: Equatable, Sendable {
        case paragraph(AttributedString)
        case heading(AttributedString)
        /// `level` 0 is the outer list; `mark` is a bullet or a number.
        case item(level: Int, mark: String, AttributedString)
        case code(String)
        /// The first row holds the titles.
        case table([[AttributedString]])
        case quote(AttributedString)
        case rule

        var length: Int {
            switch self {
            case .paragraph(let text), .heading(let text), .item(_, _, let text), .quote(let text): text.characters.count
            case .code(let text): text.count
            case .table(let rows): rows.reduce(0) { $0 + $1.reduce(0) { $0 + $1.characters.count } }
            case .rule: 0
            }
        }
    }

    let blocks: [Block]

    /// The beginning of a long text, nil when there is little or nothing to hide.
    func head(_ limit: Int) -> [Block]? {
        var used = 0, count = 0
        for block in blocks {
            if count > 0, used + block.length > limit { break }
            used += block.length
            count += 1
        }
        let hidden = blocks[count...].reduce(0) { $0 + $1.length }
        return hidden > 250 ? Array(blocks[..<count]) : nil
    }

    init(_ markdown: String) {
        var parser = Parser(lines: markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n"))
        blocks = parser.run()
    }

    /// Bold, italic, code and links inside a line. Only web links stay links.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        guard var result = try? AttributedString(markdown: text, options: options) else { return AttributedString(text) }
        for run in result.runs {
            if let link = run.link, !["http", "https"].contains(link.scheme?.lowercased() ?? "") { result[run.range].link = nil }
        }
        return result
    }

    private struct Parser {
        let lines: [String]
        var at = 0
        var blocks: [Block] = []
        var paragraph: [String] = []

        init(lines: [String]) { self.lines = lines }

        mutating func run() -> [Block] {
            while at < lines.count {
                let line = lines[at]
                let clean = line.trimmingCharacters(in: .whitespaces)
                if clean.isEmpty {
                    flush()
                    at += 1
                } else if clean.hasPrefix("```") || clean.hasPrefix("~~~") {
                    code(fence: String(clean.prefix(3)))
                } else if let title = heading(clean) {
                    add(.heading(ChatText.inline(title)))
                } else if isRule(clean) {
                    add(.rule)
                } else if at + 1 < lines.count, clean.contains("|"), isTableLine(lines[at + 1]) {
                    table()
                } else if let item = item(line) {
                    list(item)
                } else if clean.hasPrefix(">") {
                    quote()
                } else {
                    paragraph.append(clean)
                    at += 1
                }
            }
            flush()
            return blocks
        }

        private mutating func add(_ block: Block) {
            flush()
            blocks.append(block)
            at += 1
        }

        private mutating func flush() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(ChatText.inline(paragraph.joined(separator: "\n"))))
            paragraph = []
        }

        private mutating func code(fence: String) {
            flush()
            at += 1
            var inside: [String] = []
            while at < lines.count, !lines[at].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                inside.append(lines[at])
                at += 1
            }
            at += 1
            let text = inside.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !text.isEmpty { blocks.append(.code(text)) }
        }

        private func heading(_ line: String) -> String? {
            let marks = line.prefix { $0 == "#" }.count
            guard (1...6).contains(marks), line.dropFirst(marks).first == " " else { return nil }
            return line.dropFirst(marks).trimmingCharacters(in: CharacterSet(charactersIn: " #"))
        }

        private func isRule(_ line: String) -> Bool {
            guard let mark = line.first, "-*_".contains(mark) else { return false }
            let bare = line.filter { $0 != " " }
            return bare.count >= 3 && bare.allSatisfy { $0 == mark }
        }

        private func isTableLine(_ line: String) -> Bool {
            line.contains("|") && line.contains("--") && line.allSatisfy { "|-: \t".contains($0) }
        }

        private mutating func table() {
            flush()
            var rows = [cells(lines[at])]
            at += 2
            while at < lines.count, lines[at].contains("|") {
                rows.append(cells(lines[at]))
                at += 1
            }
            let width = rows[0].count
            blocks.append(.table(rows.map { row in (0..<width).map { $0 < row.count ? ChatText.inline(row[$0]) : AttributedString() } }))
        }

        private func cells(_ line: String) -> [String] {
            var clean = line.trimmingCharacters(in: .whitespaces)
            if clean.hasPrefix("|") { clean.removeFirst() }
            if clean.hasSuffix("|"), !clean.hasSuffix("\\|") { clean.removeLast() }
            return clean.replacingOccurrences(of: "\\|", with: "\u{1}").components(separatedBy: "|")
                .map { $0.replacingOccurrences(of: "\u{1}", with: "|").trimmingCharacters(in: .whitespaces) }
        }

        private struct Item {
            let indent: Int
            let mark: String
            let text: String
        }

        private func item(_ line: String) -> Item? {
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let rest = line.trimmingCharacters(in: .whitespaces)
            if let first = rest.first, "-*+•".contains(first), rest.dropFirst().first == " " {
                let text = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
                for (box, mark) in [("[ ] ", "○"), ("[x] ", "✓"), ("[X] ", "✓")] where text.hasPrefix(box) {
                    return Item(indent: indent, mark: mark, text: String(text.dropFirst(4)))
                }
                return Item(indent: indent, mark: "•", text: text)
            }
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            guard (1...3).contains(digits.count), let end = rest.dropFirst(digits.count).first, end == "." || end == ")",
                  rest.dropFirst(digits.count + 1).first == " " else { return nil }
            return Item(indent: indent, mark: "\(digits).", text: rest.dropFirst(digits.count + 2).trimmingCharacters(in: .whitespaces))
        }

        private mutating func list(_ first: Item) {
            flush()
            var text = [first.text]
            at += 1
            // The lines below that are moved to the right belong to it.
            while at < lines.count, lines[at].first == " " || lines[at].first == "\t", item(lines[at]) == nil,
                  !lines[at].trimmingCharacters(in: .whitespaces).isEmpty, !lines[at].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                text.append(lines[at].trimmingCharacters(in: .whitespaces))
                at += 1
            }
            blocks.append(.item(level: min(3, first.indent / 2), mark: first.mark, ChatText.inline(text.joined(separator: " "))))
        }

        private mutating func quote() {
            flush()
            var text: [String] = []
            while at < lines.count {
                let line = lines[at].trimmingCharacters(in: .whitespaces)
                guard line.hasPrefix(">") else { break }
                text.append(line.dropFirst().trimmingCharacters(in: .whitespaces))
                at += 1
            }
            blocks.append(.quote(ChatText.inline(text.joined(separator: "\n"))))
        }
    }
}
