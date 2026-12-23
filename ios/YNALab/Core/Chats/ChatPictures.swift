import UIKit

/// Pictures of the chats. The last ones stay in memory, more of them on the phone, so that a chat opens at once
/// and nothing is downloaded twice.
@MainActor
final class ChatPictures {
    /// Bytes on the phone; the ones not seen for longer go first.
    private nonisolated static let room = 200 << 20

    private let connection: Connection
    private let folder: URL
    private let memory = NSCache<NSString, UIImage>()
    private var loading: [String: Task<UIImage, Error>] = [:]

    init(connection: Connection, folder: URL = URL.cachesDirectory.appending(path: "chat-pictures")) {
        self.connection = connection
        self.folder = folder
        memory.totalCostLimit = 96 << 20
        Task.detached(priority: .background) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            Self.makeRoom(in: folder)
        }
    }

    /// The one in memory, without waiting.
    func known(_ chat: String, _ image: String, width: Int?) -> UIImage? {
        memory.object(forKey: Self.name(chat, image, width) as NSString)
    }

    /// `width` in pixels, nil for the original.
    func picture(_ chat: String, _ image: String, width: Int?) async throws -> UIImage {
        let name = Self.name(chat, image, width)
        if let known = memory.object(forKey: name as NSString) { return known }
        if let running = loading[name] { return try await running.value }
        let client = connection.client, file = folder.appending(path: name)
        let task = Task.detached(priority: .userInitiated) { () async throws -> UIImage in
            if let data = Self.read(file), let picture = Self.decode(data) { return picture }
            let data = try await client.image(chat: chat, image: image, width: width)
            guard let picture = Self.decode(data) else { throw BridgeError.badAnswer }
            try? data.write(to: file, options: .atomic)
            return picture
        }
        loading[name] = task
        defer { loading[name] = nil }
        let picture = try await task.value
        memory.setObject(picture, forKey: name as NSString, cost: Int(picture.size.width * picture.size.height * picture.scale * picture.scale) * 4)
        return picture
    }

    /// The picture as it is on the PC, to save it or to send it.
    func original(_ chat: String, _ image: String) async throws -> Data {
        let file = folder.appending(path: Self.name(chat, image, nil))
        if let data = await Task.detached(operation: { Self.read(file) }).value { return data }
        let data = try await connection.client.image(chat: chat, image: image, width: nil)
        await Task.detached { try? data.write(to: file, options: .atomic) }.value
        return data
    }

    private nonisolated static func name(_ chat: String, _ image: String, _ width: Int?) -> String {
        let bare = "\(chat)-\(image)".map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : "_" }
        return "\(String(bare))-\(width.map(String.init) ?? "full").jpg"
    }

    private nonisolated static func read(_ file: URL) -> Data? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return data
    }

    private nonisolated static func decode(_ data: Data) -> UIImage? {
        guard let picture = UIImage(data: data) else { return nil }
        return picture.preparingForDisplay() ?? picture
    }

    nonisolated static func makeRoom(in folder: URL, limit: Int = room) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        let known = files.compactMap { file -> (URL, Int, Date)? in
            guard let values = try? file.resourceValues(forKeys: keys) else { return nil }
            return (file, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
        var total = known.reduce(0) { $0 + $1.1 }
        for (file, size, _) in known.sorted(by: { $0.2 < $1.2 }) where total > limit {
            try? FileManager.default.removeItem(at: file)
            total -= size
        }
    }
}
