import Foundation

/// Sends at most one value at a time and never loses the last one. For sliders: a finger produces
/// sixty values per second, the PC must end up with the one where the finger stopped.
actor LatestValueSender<Value: Sendable> {
    private var pending: Value?
    private var running = false
    private let gap: Duration
    private let send: @Sendable (Value) async throws -> Void

    init(gap: Duration = .milliseconds(80), send: @escaping @Sendable (Value) async throws -> Void) {
        self.gap = gap
        self.send = send
    }

    func submit(_ value: Value) async {
        pending = value
        guard !running else { return }
        running = true
        defer { running = false }
        while let next = pending {
            pending = nil
            try? await send(next)
            try? await Task.sleep(for: gap)
        }
    }
}
