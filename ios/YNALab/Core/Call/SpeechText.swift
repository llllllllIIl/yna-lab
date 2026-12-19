import Foundation

/// Turns Claude's text into something worth hearing: no code, commands, paths, links or markdown symbols.
enum SpeechText {
    static func clean(_ text: String) -> String {
        var s = text
        // Code blocks and inline code are for reading, not listening.
        s = s.replacingOccurrences(of: "```[\\s\\S]*?```", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "`[^`]*`", with: " ", options: .regularExpression)
        // Links and file paths.
        s = s.replacingOccurrences(of: "https?://\\S+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "[A-Za-z]:\\\\\\S*", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?<![\\w])/(?:[\\w.-]+/)+[\\w.-]*", with: " ", options: .regularExpression)
        // Long technical tokens (ids, hashes, command switches).
        s = s.replacingOccurrences(of: "\\S{28,}", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?<!\\w)-{1,2}[A-Za-z][\\w-]*", with: " ", options: .regularExpression)
        // Markdown decoration.
        s = s.replacingOccurrences(of: "[*_#>|]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?m)^\\s*[-•]\\s+", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: " ([,.;:!?])", with: "$1", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What to ask aloud when Claude needs permission; the technical detail is shown on screen instead.
    static func permissionQuestion(tool: String) -> String {
        switch tool {
        case "Bash", "PowerShell": "Posso eseguire un comando sul PC?"
        case "Write": "Posso creare un file sul PC?"
        case "Edit", "NotebookEdit": "Posso modificare un file sul PC?"
        case "mcp__ynalab__click": "Posso cliccare sullo schermo?"
        case "mcp__ynalab__type_text": "Posso scrivere del testo sul PC?"
        case "mcp__ynalab__key": "Posso premere dei tasti sul PC?"
        case "mcp__ynalab__scroll": "Posso scorrere la pagina?"
        case "WebFetch", "WebSearch": "Posso cercare su internet?"
        default: "Posso procedere?"
        }
    }
}
