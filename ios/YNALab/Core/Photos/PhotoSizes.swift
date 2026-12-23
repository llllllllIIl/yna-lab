import Foundation

/// How much space each photo takes. Asking iOS is slow, so what is known stays in a small file.
actor PhotoSizes {
    private let library: PhotoLibrary
    private let file: URL
    private var known: [String: (stamp: Int, bytes: Int64)] = [:]
    private var isLoaded = false

    init(_ library: PhotoLibrary, file: URL) {
        self.library = library
        self.file = file
    }

    /// The sizes already known of these photos. One that was edited must be measured again.
    func known(for items: [PhotoItem]) -> [String: Int64] {
        load()
        var sizes: [String: Int64] = [:]
        for item in items {
            if let entry = known[item.id], entry.stamp == Self.stamp(item) { sizes[item.id] = entry.bytes }
        }
        return sizes
    }

    /// Measures a few photos.
    func measure(_ items: [PhotoItem]) async -> [String: Int64] {
        load()
        let sizes = await library.sizes(of: items.map(\.id))
        var text = ""
        for item in items {
            guard let bytes = sizes[item.id] else { continue }
            known[item.id] = (Self.stamp(item), bytes)
            text += "\(item.id)\t\(Self.stamp(item))\t\(bytes)\n"
        }
        append(text)
        return sizes
    }

    private static func stamp(_ item: PhotoItem) -> Int { Int(item.modified?.timeIntervalSince1970 ?? 0) }

    private func load() {
        guard !isLoaded else { return }
        isLoaded = true
        guard let data = try? Data(contentsOf: file) else { return }
        for row in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = row.split(separator: "\t")
            guard parts.count == 3, let stamp = Int(parts[1]), let bytes = Int64(parts[2]) else { continue }
            known[String(parts[0])] = (stamp, bytes)
        }
    }

    private func append(_ text: String) {
        guard !text.isEmpty else { return }
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(text.utf8))
        } else {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: file)
        }
    }
}
