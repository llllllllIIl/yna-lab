import Foundation
import OSLog

/// What the app did and what went wrong, kept on the phone and sent to the user's own PC on request
/// (POST /diagnostics/phone). Never put here: tokens, text of chats or speech, agenda titles, photo names, addresses.
actor PhoneLog {
    enum Area: String, Codable { case net, audio, alarm, call, photo, screen, life }
    enum Level: String, Codable { case info, warning, error }

    static let shared = PhoneLog()

    private struct Entry: Encodable {
        let t: Date
        let level: Level
        let area: Area
        let msg: String
        let data: [String: String]?
    }

    private static let maxBytes = 1_000_000
    private let folder: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = .withoutEscapingSlashes
        return e
    }()
    private let system = Logger(subsystem: "com.ynalab.app", category: "app")

    init(folder: URL = URL.cachesDirectory.appending(path: "logs", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    nonisolated static func info(_ area: Area, _ msg: String, _ data: [String: String]? = nil) { write(.info, area, msg, data) }
    nonisolated static func warning(_ area: Area, _ msg: String, _ data: [String: String]? = nil) { write(.warning, area, msg, data) }
    nonisolated static func error(_ area: Area, _ msg: String, _ data: [String: String]? = nil) { write(.error, area, msg, data) }

    private nonisolated static func write(_ level: Level, _ area: Area, _ msg: String, _ data: [String: String]?) {
        let now = Date()
        Task.detached(priority: .utility) { await shared.append(level, area, msg, data, at: now) }
    }

    private var current: URL { folder.appending(path: "phone.jsonl") }
    private var previous: URL { folder.appending(path: "phone.1.jsonl") }

    func append(_ level: Level, _ area: Area, _ msg: String, _ data: [String: String]?, at time: Date) {
        system.log(level: level == .error ? .error : .default, "\(area.rawValue, privacy: .public): \(msg, privacy: .public)")
        guard var line = try? encoder.encode(Entry(t: time, level: level, area: area, msg: msg, data: data)) else { return }
        line.append(0x0A)
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        if let size = try? files.attributesOfItem(atPath: current.path)[.size] as? Int, size + line.count > Self.maxBytes {
            try? files.removeItem(at: previous)
            try? files.moveItem(at: current, to: previous)
        }
        if let handle = try? FileHandle(forWritingTo: current) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: current)
        }
    }

    /// Both files, oldest first.
    func contents() -> Data {
        ((try? Data(contentsOf: previous)) ?? Data()) + ((try? Data(contentsOf: current)) ?? Data())
    }
}
