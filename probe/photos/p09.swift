/// Resumes a continuation once, whoever arrives first.
final class Once<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    init(_ c: CheckedContinuation<T, Never>) { continuation = c }
    func resume(_ value: T) {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock()
        c?.resume(returning: value)
    }
}

enum ActiveTimeWatchdog {
    static func run(seconds: Int, _ fire: @escaping @Sendable () -> Void) {
        Task { @MainActor in
            var active = 0
            while active < seconds {
                try? await Task.sleep(for: .seconds(1))
                if UIApplication.shared.applicationState == .active { active += 1 }
            }
            fire()
        }
    }
}
