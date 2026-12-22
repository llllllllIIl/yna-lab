import Foundation

/// The words in the field are also on the PC, letter by letter: a change becomes "erase so many characters, then write
/// this". It works for typing, for corrections of the keyboard and for dictation, which rewrites earlier words.
enum TypingDiff {
    static func edit(from old: String, to new: String) -> (erase: Int, text: String) {
        let common = zip(old, new).prefix { $0 == $1 }.count
        return (old.count - common, String(new.dropFirst(common)))
    }
}

/// Ctrl, Alt, Maiusc and Win on the row of keys: one tap lights them for the next key, two quick taps keep them,
/// another tap lets them go.
struct Modifiers: Equatable {
    enum Key: String, CaseIterable { case ctrl, alt, shift, win }
    enum State { case off, once, locked }

    private var states: [Key: State] = [:]
    private var tapped: [Key: TimeInterval] = [:]

    var isActive: Bool { states.values.contains { $0 != .off } }

    func state(_ key: Key) -> State { states[key] ?? .off }

    mutating func tap(_ key: Key, at now: TimeInterval) {
        switch state(key) {
        case .off: states[key] = .once
        case .once: states[key] = now - (tapped[key] ?? 0) < 0.4 ? .locked : .off
        case .locked: states[key] = .off
        }
        tapped[key] = now
    }

    /// "ctrl+shift+left". The ones lit for one key only go off.
    mutating func combine(_ key: String) -> String {
        let active = Key.allCases.filter { state($0) != .off }
        for modifier in active where state(modifier) == .once { states[modifier] = .off }
        return (active.map(\.rawValue) + [key]).joined(separator: "+")
    }

    /// The PC's name of a key typed on the iPhone's keyboard; nil when it can only be written.
    static func name(of text: String) -> String? {
        if text == " " { return "space" }
        let letter = text.lowercased()
        guard letter.count == 1, let scalar = letter.unicodeScalars.first, scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) else { return nil }
        return letter
    }
}
