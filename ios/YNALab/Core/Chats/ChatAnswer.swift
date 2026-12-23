import Foundation

/// The user's choices for a question with options, and the words that say them.
struct ChatAnswer: Equatable, Sendable {
    let question: ChatQuestion
    private(set) var chosen: [Int: [String]] = [:]

    init(_ question: ChatQuestion) { self.question = question }

    var isComplete: Bool { question.items.indices.allSatisfy { !(chosen[$0] ?? []).isEmpty } }

    func isChosen(_ label: String, in item: Int) -> Bool { chosen[item]?.contains(label) ?? false }

    mutating func choose(_ label: String, in item: Int) {
        guard question.items.indices.contains(item) else { return }
        if question.items[item].multi {
            var labels = chosen[item] ?? []
            if let i = labels.firstIndex(of: label) { labels.remove(at: i) } else { labels.append(label) }
            // In the order of the question, whatever the order of the touches.
            chosen[item] = question.items[item].options.map(\.label).filter(labels.contains)
        } else {
            chosen[item] = [label]
        }
    }

    /// What Claude receives.
    var text: String {
        guard question.items.count > 1 else { return (chosen[0] ?? []).joined(separator: ", ") }
        return question.items.enumerated().map { i, item in "\(item.header ?? item.text): \((chosen[i] ?? []).joined(separator: ", "))" }.joined(separator: "\n")
    }
}

extension ChatQuestion {
    /// One picture for each option, when that is what the question is about: by name, or in the same order.
    func pictures(from images: [ChatImage]) -> [ChatImage]? {
        guard items.count == 1, let options = items.first?.options, options.count > 1, images.count == options.count else { return nil }
        let named = options.map { option in images.first { $0.caption.map { Self.plain($0).contains(Self.plain(option.label)) } ?? false } }
        let found = named.compactMap { $0 }
        return Set(found.map(\.id)).count == options.count ? found : images
    }

    private static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
}
