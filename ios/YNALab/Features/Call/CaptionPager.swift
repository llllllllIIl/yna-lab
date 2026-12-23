import UIKit

/// Cuts a long sentence into pieces of two lines and finds the one being said.
@MainActor
final class CaptionPager {
    struct Page: Equatable {
        var index = 0
        /// What was already said, and what comes next.
        var said = ""
        var coming = ""
    }

    private var text = ""
    private var width: CGFloat = 0
    private var size: CGFloat = 0
    private var pages: [String] = []

    /// `spoken`: 0…1 of the whole sentence.
    func page(of text: String, spoken: Double, width: CGFloat, size: CGFloat) -> Page {
        if text != self.text || width != self.width || size != self.size {
            (self.text, self.width, self.size) = (text, width, size)
            let font = UIFont.systemFont(ofSize: size, weight: .semibold)
            let limit = font.lineHeight * 2.2
            pages = Self.split(text) { piece in
                (piece as NSString).boundingRect(with: CGSize(width: width - 4, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
                                                 attributes: [.font: font], context: nil).height < limit
            }
        }
        return Self.place(in: pages, spoken: spoken)
    }

    /// Pieces that fit, cut where the voice would breathe when that does not leave a piece too short.
    nonisolated static func split(_ text: String, fits: (String) -> Bool) -> [String] {
        let words = keepingUnits(text.split(whereSeparator: \.isWhitespace).map(String.init))
        var pages: [String] = [], piece: [String] = []
        for word in words {
            if piece.isEmpty || fits((piece + [word]).joined(separator: " ")) {
                piece.append(word)
                continue
            }
            let pause = piece.lastIndex { ",;:.?!…".contains($0.last ?? " ") } ?? piece.count - 1
            let cut = pause + 1 >= piece.count / 2 ? pause + 1 : piece.count
            pages.append(piece[..<cut].joined(separator: " "))
            piece = Array(piece[cut...]) + [word]
        }
        if !piece.isEmpty { pages.append(piece.joined(separator: " ")) }
        return pages
    }

    /// "4,8 GB" is never cut in two.
    private nonisolated static func keepingUnits(_ words: [String]) -> [String] {
        let units: Set<String> = ["GB", "MB", "KB", "TB", "GHz", "MHz", "Hz", "km", "kg", "m", "W", "€", "%"]
        var joined: [String] = []
        for word in words {
            if let last = joined.last, last.last?.isNumber == true, units.contains(word.trimmingCharacters(in: .punctuationCharacters.subtracting(["%"]))) {
                joined[joined.count - 1] = last + "\u{00A0}" + word
            } else {
                joined.append(word)
            }
        }
        return joined
    }

    /// The piece that contains this point of the sentence; words are lit whole.
    nonisolated static func place(in pages: [String], spoken: Double) -> Page {
        guard !pages.isEmpty else { return Page() }
        let total = pages.reduce(0) { $0 + $1.count }
        var left = Int((Double(total) * min(1, max(0, spoken))).rounded())
        for (index, page) in pages.enumerated() {
            if left <= page.count && (left < page.count || index == pages.count - 1) {
                var end = page.index(page.startIndex, offsetBy: left)
                if left > 0 { while end < page.endIndex, !page[end].isWhitespace { end = page.index(after: end) } }
                return Page(index: index, said: String(page[..<end]), coming: String(page[end...]))
            }
            left -= page.count
        }
        return Page(index: pages.count - 1, said: pages[pages.count - 1], coming: "")
    }
}
