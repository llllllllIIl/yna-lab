import Foundation

/// How busy a part of the PC is.
enum Load: String, CaseIterable, Identifiable {
    case cpu, ram, gpu

    var id: String { rawValue }
    var name: String { rawValue.uppercased() }

    /// 0…1; nil when the PC cannot tell.
    func value(in status: PCStatus) -> Double? {
        let percent: Double? = switch self {
        case .cpu: status.cpu
        case .ram: status.ram
        case .gpu: status.gpu
        }
        return percent.map { min(1, max(0, $0 / 100)) }
    }
}

/// The values of the last sixty seconds, noted while somebody looks.
struct LastMinute {
    struct Note: Equatable {
        let at: Date
        let status: PCStatus
    }

    private(set) var notes: [Note] = []

    mutating func add(_ status: PCStatus, at time: Date) {
        // After a pause the old values say nothing about this minute.
        if let last = notes.last, time.timeIntervalSince(last.at) > 6 || time < last.at { notes = [] }
        notes.append(Note(at: time, status: status))
        notes.removeAll { time.timeIntervalSince($0.at) > 60 }
    }

    /// Seconds before the last note and value 0…1, oldest first.
    func line(_ load: Load) -> [(ago: TimeInterval, value: Double)] {
        guard let end = notes.last?.at else { return [] }
        return notes.compactMap { note in load.value(in: note.status).map { (end.timeIntervalSince(note.at), $0) } }
    }

    /// From 95 % for at least half a minute.
    func isNearlyFull(_ load: Load) -> Bool {
        let line = line(load)
        guard let last = line.last, last.value >= 0.95 else { return false }
        let since = line.last { $0.value < 0.95 }?.ago ?? line.first?.ago ?? 0
        return since > 30
    }
}
