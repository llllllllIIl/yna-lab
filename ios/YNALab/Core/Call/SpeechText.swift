import Foundation

/// Turns Claude's text into something worth hearing: no code, commands, paths, links, file names or symbols.
/// The PC cleans its sentences too; this is the last guard before the voice.
enum SpeechText {
    /// What is shown and said. Empty: there is nothing for the ear in it.
    static func clean(_ text: String) -> String {
        guard !isMachineTalk(text) else { return "" }
        var s = text
        for (pattern, replacement) in rules { s = s.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression) }
        s = s.replacingMatches(of: "\\b([\\w-]+)\\.(?:\(extensions))\\b") { fileName($0) }
        s = s.replacingMatches(of: "`([^`\\n]*)`") { isPlainName($0) ? $0 : " " }
        for (pattern, replacement) in lastRules { s = s.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression) }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-\n\t"))
        return s.filter { $0.isLetter || $0.isNumber }.count < 2 ? "" : s
    }

    /// For the iPhone's voice, that reads symbols one by one. The PC's voice does this by itself.
    static func aloud(_ text: String) -> String {
        units.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
    }

    /// An error of Claude Code or of a program, in English: it says nothing to the user and sounds terrible.
    static func isMachineTalk(_ text: String) -> Bool {
        let start = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if start.range(of: "^(?:API Error|Error\\b|Exception|Traceback|Fatal|\\{\\s*\"|\\[\\s*\\{)", options: .regularExpression) != nil { return true }
        let words = start.lowercased().split { !$0.isLetter }.map(String.init)
        guard words.contains(where: failures.contains) else { return false }
        return words.filter(english.contains).count >= 2
    }

    private static let failures: Set<String> = ["error", "failed", "failure", "invalid", "unable", "denied", "timeout", "unauthorized", "overloaded", "exceeded", "refused", "unavailable",
        "exception", "cannot", "couldn", "limit", "expired", "login"]
    private static let english: Set<String> = ["the", "is", "was", "to", "of", "your", "you", "please", "has", "have", "not", "and", "for", "with", "this", "that", "try", "again", "been", "at", "run", "will"]

    // MARK: Rules

    private static let before = "(?:\\b(?:in|su|da|a|di|nel|nella|al|alla|sul|sulla|dal|dalla|presso|cartella|file|qui|link|comando)\\b:?\\s+)*"
    private static let extensions = "blend|png|jpe?g|webp|gif|exr|tiff?|psd|pdf|docx?|xlsx?|pptx?|txt|md|csv|json|xml|ya?ml|toml|html?|css|js|tsx?|jsx|py|cs|swift|cpp|java|sh|ps1|bat|cmd|exe|msi|dll|log|zip|rar|7z|mp3|wav|mp4|mov|mkv|avi|obj|fbx|stl|glb|ini|cfg|db|lnk"

    private static let rules: [(String, String)] = [
        // Blocks of code, also one that never closes.
        ("```[\\s\\S]*?(?:```|$)", " "),
        // The words of a link, not its address.
        ("!?\\[([^\\]]*)\\]\\([^)]*\\)", "$1"),
        // A place is dropped with the words that lead to it: "salvato in C:\\…" becomes "salvato".
        (before + "`?(?:https?://|www\\.)[^\\s`<>()»\"]*[^\\s`<>()»\".,;:!?]`?", " "),
        (before + "`?\\b[A-Za-z]:\\\\(?:[^\\\\`\"»:\\n]+\\\\)*[^\\s\\\\`\"»,;:!?]*[^\\s\\\\`\"».,;:!?]`?", " "),
        (before + "`?(?<![\\w/])~?/(?:[\\w.@-]+/)+[\\w.-]*[\\w-]`?", " "),
    ]

    private static let lastRules: [(String, String)] = [
        ("\\b[\\w.+-]+@[\\w-]+\\.[\\w.]+", " "),
        ("</?[A-Za-z][^>]*>", ""),
        // Names of tools and commands: mcp__server__tool, Stop-Process, npm run.
        ("\\bmcp__\\w+", " "),
        ("\\b[A-Z][a-z]+-[A-Z][A-Za-z]+\\b", " "),
        ("\\b(?:Bash|PowerShell|WebFetch|WebSearch|TodoWrite|MultiEdit|NotebookEdit)\\b", " "),
        ("(?<!\\w)-{1,2}[A-Za-z][\\w-]*", " "),
        // Identifiers and hashes.
        ("\\b(?=\\w*\\d)(?=\\w*[a-fA-F])[0-9a-fA-F]{8,}(?:-[0-9a-fA-F]{4,})*\\b", " "),
        ("\\S{32,}", " "),
        ("(?<=\\w)_(?=\\w)", " "),
        // Markdown.
        ("(?m)^\\s*(?:#{1,6}|>|[-*+•–]|\\d{1,2}[.)])\\s+", ""),
        ("\\s*(?:—|–|→|⇒|=>|->)\\s*", ", "),
        ("[*_#>|<{}\\[\\]\\\\~^`]+", " "),
        ("(?!°)[\\p{So}\\p{Sk}\\p{Cs}\\x{FE0F}\\x{200D}]", ""),
        ("\\bfile un file\\b", "file"),
        ("\\(\\s*\\)", " "),
        ("«\\s*»|\"\\s*\"", " "),
        ("\\s+", " "),
        ("\\s+([,.;:!?…)])", "$1"),
        ("([,;:])[,;:]+", "$1"),
        ("[,;:]+([.!?])", "$1"),
    ]

    /// "`Blender`" is the name of something, "`git status`" and "`Stop-Process`" are commands.
    private static func isPlainName(_ code: String) -> Bool {
        code.range(of: "^[\\p{L}\\d]+(?:[ -][\\p{L}\\d]+){0,3}$", options: .regularExpression) != nil
            && code.range(of: "^(?:[A-Z][a-z]+-[A-Z]|(?:git|npm|npx|node|dotnet|python|pip|winget|cd|ls|dir|ssh|curl|cmd|taskkill|start|sudo)\\b)", options: .regularExpression) == nil
    }

    /// "villa_finale.blend" is "villa finale"; a name that is not made of words is just a file.
    private static func fileName(_ base: String) -> String {
        let words = base.replacingOccurrences(of: "[_-]+", with: " ", options: .regularExpression)
        let digits = words.filter(\.isNumber).count
        return digits > 4 || words.count > 30 ? "un file" : words
    }

    private static let units: [(String, String)] = [
        ("(?<=\\d)\\s?GB\\b", " giga"), ("(?<=\\d)\\s?MB\\b", " mega"), ("(?<=\\d)\\s?KB\\b", " kappa"), ("(?<=\\d)\\s?TB\\b", " tera"),
        ("(?<=\\d)\\s?GHz\\b", " gigahertz"), ("(?<=\\d)\\s?%", " per cento"), ("(?<=\\d)\\s?°C?", " gradi"), ("(?<=\\d)\\s?ms\\b", " millisecondi"),
        ("(?<=\\d)\\s?€|€\\s?(?=\\d)", " euro "), ("\\bCPU\\b", "processore"), ("\\bGPU\\b", "scheda grafica"), ("\\bRAM\\b", "memoria"), ("\\bPC\\b", "pi ci"),
        ("\\b(\\d{1,2}):00\\b", "$1"), ("\\b(\\d{1,2}):0(\\d)\\b", "$1 e $2"), ("\\b(\\d{1,2}):(\\d{2})\\b", "$1 e $2"),
        ("\\s&\\s", " e "), ("\\bes\\.", "per esempio"), ("\\becc\\.", "eccetera"), ("\\s{2,}", " "),
    ]
}

private extension String {
    /// Replaces each match with what `with` makes of its first group.
    func replacingMatches(of pattern: String, with replacement: (String) -> String) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return self }
        var result = "", end = startIndex
        for match in expression.matches(in: self, range: NSRange(startIndex..., in: self)) {
            guard let whole = Range(match.range, in: self), let group = Range(match.range(at: 1), in: self) else { continue }
            result += self[end..<whole.lowerBound] + replacement(String(self[group]))
            end = whole.upperBound
        }
        return result + self[end...]
    }
}
