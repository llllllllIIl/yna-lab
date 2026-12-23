import SwiftData
import UIKit

/// The appointments and the alarms on this phone.
enum Storage {
    struct Opened {
        let container: ModelContainer
        /// The file could not be opened yet and is untouched: what is written now is lost, it must be tried again.
        var isWaiting = false
        /// The file was damaged: it was set aside and a new one begins.
        var isNew = false
    }

    @MainActor
    static func open() -> Opened {
        if LaunchOptions.demo { return Opened(container: inMemory()) }
        return open(ModelConfiguration(schema: schema), canJudge: UIApplication.shared.isProtectedDataAvailable && hasRoom)
    }

    /// Never crashes at every start and never overwrites.
    /// - canJudge: the phone is unlocked and has room, so a file that does not open is really damaged.
    static func open(_ configuration: ModelConfiguration, canJudge: Bool) -> Opened {
        do {
            return Opened(container: try ModelContainer(for: schema, configurations: configuration))
        } catch {
            PhoneLog.error(.life, "store not readable", ["error": String(describing: error).prefix(300).description, "waits": String(!canJudge)])
            guard canJudge else { return Opened(container: inMemory(), isWaiting: true) }
            setAside(configuration.url)
            guard let new = try? ModelContainer(for: schema, configurations: configuration) else { return Opened(container: inMemory(), isWaiting: true) }
            return Opened(container: new, isNew: true)
        }
    }

    static var schema: Schema { Schema([AgendaItem.self, AlarmEntry.self]) }

    private static var hasRoom: Bool {
        let free = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        return free.map { $0 > 50_000_000 } ?? false
    }

    private static func inMemory() -> ModelContainer {
        do {
            return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        } catch {
            fatalError("No store can be created: \(error)")
        }
    }

    private static func setAside(_ url: URL) {
        let stamp = Int(Date().timeIntervalSince1970)
        for suffix in ["", "-wal", "-shm"] {
            let file = URL(filePath: url.path + suffix)
            try? FileManager.default.moveItem(at: file, to: URL(filePath: "\(url.path)-\(stamp)\(suffix)"))
        }
    }
}
