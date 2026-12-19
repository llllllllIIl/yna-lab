import Foundation
import SwiftData

@Model
final class AgendaItem {
    var title: String
    var start: Date
    var end: Date
    var priority: Bool
    var done: Bool
    var notes: String

    init(title: String, start: Date, end: Date, priority: Bool = false, done: Bool = false, notes: String = "") {
        self.title = title
        self.start = start
        self.end = end
        self.priority = priority
        self.done = done
        self.notes = notes
    }
}

/// Plain copy used by logic and tests, independent of SwiftData.
struct AgendaEntry: Equatable {
    var title: String
    var start: Date
    var end: Date
    var priority = false
    var done = false
}

extension AgendaItem {
    var entry: AgendaEntry { AgendaEntry(title: title, start: start, end: end, priority: priority, done: done) }
}
