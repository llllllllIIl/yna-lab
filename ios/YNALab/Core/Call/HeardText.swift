import Foundation

/// Puts right the words that the Italian recognizer always gets wrong in these conversations.
enum HeardText {
    /// For the recognizers that accept hints.
    static let hints = ["Claude", "YNA Lab", "chat", "desktop", "rendering", "render", "Blender", "PowerShell", "Spotify", "Chrome", "Discord", "Steam", "browser", "file", "PC"]

    static func corrected(_ text: String) -> String {
        rules.reduce(text) { text, rule in
            text.replacingOccurrences(of: rule.pattern, with: rule.with, options: [.regularExpression, .caseInsensitive])
        }
    }

    // "Cloud" is also a real word: it is Claude only where somebody is called or named.
    private static let rules: [(pattern: String, with: String)] = [
        ("\\b(?:claud|clode|clod|klaud)\\b", "Claude"),
        ("^cloud\\b", "Claude"),
        ("\\b(ciao|ehi|hey|ok|senti|grazie|chiedi a|di' a|chat di|chat con|parlare con)(,?) cloud\\b", "$1$2 Claude"),
        ("\\bclaude\\b", "Claude"),
        ("\\b(?:renderin|renderint|rendere in(?= (?:del|della|di|video)\\b))", "rendering"),
        ("\\bciat\\b", "chat"),
        ("\\bblender\\b", "Blender"),
        ("\\bspotifai\\b", "Spotify"),
        ("\\bpi ci\\b", "PC"),
    ]
}
