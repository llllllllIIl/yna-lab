import Foundation
import SwiftData

/// The appointments and the alarms on this phone.
enum Storage {
    @MainActor
    static func open() -> ModelContainer {
        let schema = Schema([AgendaItem.self, AlarmEntry.self])
        if LaunchOptions.demo { return inMemory(schema) }
        let configuration = ModelConfiguration(schema: schema)
        do {
            return try ModelContainer(for: schema, configurations: configuration)
        } catch {
            // Never crash at every start and never overwrite: the unreadable file is set aside and a new one begins.
            PhoneLog.error(.life, "store not readable", ["error": String(describing: error).prefix(300).description])
            setAside(configuration.url)
            return (try? ModelContainer(for: schema, configurations: configuration)) ?? inMemory(schema)
        }
    }

    private static func inMemory(_ schema: Schema) -> ModelContainer {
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
