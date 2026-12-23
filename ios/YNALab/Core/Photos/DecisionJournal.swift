import Foundation

/// The decisions about the whole library, as they result from the journal.
struct Decisions: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        let choice: PhotoChoice
        /// Grows with every decision: the order in which they were taken.
        let turn: Int
    }

    /// What was deleted for good, month by month.
    struct Freed: Equatable, Sendable {
        var count = 0
        var bytes: Int64 = 0
    }

    private(set) var entries: [String: Entry] = [:]
    private(set) var freed: [String: Freed] = [:]
    private var turn = 0

    subscript(id: String) -> PhotoChoice? { entries[id]?.choice }

    var bin: [String] {
        entries.filter { $0.value.choice == .bin }.sorted { $0.value.turn < $1.value.turn }.map(\.key)
    }

    func inOrder(_ ids: [String]) -> [String] {
        ids.sorted { (entries[$0]?.turn ?? .max) < (entries[$1]?.turn ?? .max) }
    }

    mutating func apply(_ line: JournalLine) {
        switch line {
        case .choice(let id, let choice):
            turn += 1
            entries[id] = Entry(choice: choice, turn: turn)
        case .undo(let id): entries[id] = nil
        case .deleted(let id, let month, let bytes):
            entries[id] = nil
            freed[month, default: Freed()].count += 1
            freed[month, default: Freed()].bytes += bytes
        case .freed(let month, let count, let bytes):
            freed[month, default: Freed()].count += count
            freed[month, default: Freed()].bytes += bytes
        }
    }

    /// The same decisions in as few lines as possible.
    var lines: [JournalLine] {
        freed.sorted { $0.key < $1.key }.map { .freed(month: $0.key, count: $0.value.count, bytes: $0.value.bytes) }
            + entries.sorted { $0.value.turn < $1.value.turn }.map { .choice($0.key, $0.value.choice) }
    }
}

/// One line of the journal. The last one about a photo counts.
enum JournalLine: Equatable, Sendable {
    case choice(String, PhotoChoice)
    /// The photo is to be decided again.
    case undo(String)
    /// The user confirmed and iOS deleted it.
    case deleted(String, month: String, bytes: Int64)
    /// Many deletions put together.
    case freed(month: String, count: Int, bytes: Int64)

    var text: String {
        switch self {
        case .choice(let id, let choice): "\(choice.rawValue)\t\(id)\n"
        case .undo(let id): "U\t\(id)\n"
        case .deleted(let id, let month, let bytes): "X\t\(id)\t\(month)\t\(bytes)\n"
        case .freed(let month, let count, let bytes): "F\t\(month)\t\(count)\t\(bytes)\n"
        }
    }

    init?(_ text: Substring) {
        let parts = text.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, !parts[1].isEmpty else { return nil }
        switch parts[0] {
        case "U": self = .undo(parts[1])
        case "X":
            guard parts.count == 4, let bytes = Int64(parts[3]) else { return nil }
            self = .deleted(parts[1], month: parts[2], bytes: bytes)
        case "F":
            guard parts.count == 4, let count = Int(parts[2]), let bytes = Int64(parts[3]) else { return nil }
            self = .freed(month: parts[1], count: count, bytes: bytes)
        default:
            guard let choice = PhotoChoice(rawValue: parts[0]) else { return nil }
            self = .choice(parts[1], choice)
        }
    }
}

/// Every decision is added at once to the end of a small file: iOS may close the app at any moment and nothing is lost.
/// Used from one thread at a time: the lines are written by a queue, in the order they are given.
final class DecisionJournal: @unchecked Sendable {
    let file: URL
    private let queue = DispatchQueue(label: "com.ynalab.photos.journal", qos: .userInitiated)
    private var handle: FileHandle?

    init(file: URL) { self.file = file }

    /// Reads the decisions, and rewrites the file when most of its lines no longer count.
    /// - older: the photos kept with version 1, taken in only when there is no journal yet.
    func load(older: [String] = []) -> Decisions {
        queue.sync {
            var decisions = Decisions()
            guard let data = try? Data(contentsOf: file) else {
                for id in older { decisions.apply(.choice(id, .keep)) }
                if !older.isEmpty { rewrite(decisions) }
                return decisions
            }
            let (lines, isWhole) = Self.parse(data)
            for line in lines { decisions.apply(line) }
            // A line cut in half by a sudden end must not spoil the next one.
            if !isWhole || lines.count > decisions.entries.count * 2 + 1000 { rewrite(decisions) }
            return decisions
        }
    }

    /// The complete lines, and whether the file ends with one.
    static func parse(_ data: Data) -> (lines: [JournalLine], isWhole: Bool) {
        let text = String(decoding: data, as: UTF8.self)
        var rows = text.split(separator: "\n", omittingEmptySubsequences: false)
        let tail = rows.popLast() ?? ""
        return (rows.compactMap(JournalLine.init), tail.isEmpty)
    }

    func add(_ lines: [JournalLine]) {
        guard !lines.isEmpty else { return }
        queue.async { [self] in
            do {
                if handle == nil { handle = try open() }
                try handle?.write(contentsOf: Data(lines.map(\.text).joined().utf8))
            } catch {
                handle = nil
                PhoneLog.error(.photo, "decision not written", ["error": String(describing: error).prefix(200).description])
            }
        }
    }

    /// Waits until everything given so far is on the disk.
    func flush() {
        queue.sync { try? handle?.synchronize() }
    }

    private func open() throws -> FileHandle {
        let files = FileManager.default
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !files.fileExists(atPath: file.path) { try Data().write(to: file) }
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        return handle
    }

    private func rewrite(_ decisions: Decisions) {
        try? handle?.close()
        handle = nil
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try Data(decisions.lines.map(\.text).joined().utf8).write(to: file, options: .atomic)
        } catch {
            PhoneLog.error(.photo, "journal not rewritten", ["error": String(describing: error).prefix(200).description])
        }
    }
}
