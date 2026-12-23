import SwiftData
import XCTest
@testable import YNALab

/// The models as version 1 wrote them.
enum Version1 {
    @Model
    final class AgendaItem {
        var title: String
        var start: Date
        var end: Date
        var priority: Bool
        var done: Bool
        var notes: String

        init(title: String, start: Date, end: Date, priority: Bool, done: Bool, notes: String) {
            self.title = title
            self.start = start
            self.end = end
            self.priority = priority
            self.done = done
            self.notes = notes
        }
    }

    @Model
    final class AlarmEntry {
        @Attribute(.unique) var id: UUID
        var hour: Int
        var minute: Int
        var weekdays: [Int]
        var caller: String
        var sound: String
        var enabled: Bool

        init(id: UUID, hour: Int, minute: Int, weekdays: [Int], caller: String, sound: String, enabled: Bool) {
            self.id = id
            self.hour = hour
            self.minute = minute
            self.weekdays = weekdays
            self.caller = caller
            self.sound = sound
            self.enabled = enabled
        }
    }
}

/// What the user saved with version 1 is still there after the update.
@MainActor
final class StorageTests: XCTestCase {
    func testTheStoreOfVersion1OpensWithEverythingInIt() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).store")
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let start = Date(timeIntervalSince1970: 1_800_000_000), alarm = UUID()
        try autoreleasepool {
            let schema = Schema([Version1.AgendaItem.self, Version1.AlarmEntry.self])
            let old = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            old.mainContext.insert(Version1.AgendaItem(title: "Dentista", start: start, end: start + 1800, priority: true, done: false, notes: "Portare le lastre"))
            old.mainContext.insert(Version1.AlarmEntry(id: alarm, hour: 7, minute: 30, weekdays: [2, 3], caller: "Claude", sound: "suoneria-soft.caf", enabled: true))
            try old.mainContext.save()
        }

        let schema = Schema([AgendaItem.self, AlarmEntry.self])
        let new = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let items = try new.mainContext.fetch(FetchDescriptor<AgendaItem>())
        XCTAssertEqual(items.map(\.title), ["Dentista"])
        XCTAssertEqual(items.first?.start, start)
        XCTAssertEqual(items.first?.end, start + 1800)
        XCTAssertEqual(items.first?.priority, true)
        XCTAssertEqual(items.first?.notes, "Portare le lastre")
        let alarms = try new.mainContext.fetch(FetchDescriptor<AlarmEntry>())
        XCTAssertEqual(alarms.map(\.id), [alarm])
        XCTAssertEqual(alarms.first?.hour, 7)
        XCTAssertEqual(alarms.first?.weekdays, [2, 3])
        XCTAssertEqual(alarms.first?.sound, "suoneria-soft.caf")
    }

    func testAFileThatDoesNotOpenIsSetAsideOnlyWhenItIsDamaged() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "default.store"), damaged = Data(repeating: 7, count: 8192)
        try damaged.write(to: url)
        let configuration = ModelConfiguration(schema: Storage.schema, url: url)

        // Locked phone or no room: nothing is touched.
        let waiting = Storage.open(configuration, canJudge: false)
        XCTAssertTrue(waiting.isWaiting)
        XCTAssertEqual(try Data(contentsOf: url), damaged)

        let new = Storage.open(configuration, canJudge: true)
        XCTAssertTrue(new.isNew)
        XCTAssertFalse(new.isWaiting)
        new.container.mainContext.insert(AgendaItem(title: "a", start: .now, end: .now))
        try new.container.mainContext.save()
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { (try? Data(contentsOf: $0)) == damaged }
        XCTAssertEqual(kept.count, 1)

        let again = Storage.open(configuration, canJudge: true)
        XCTAssertFalse(again.isNew || again.isWaiting)
        XCTAssertEqual(try again.container.mainContext.fetchCount(FetchDescriptor<AgendaItem>()), 1)
    }
}
