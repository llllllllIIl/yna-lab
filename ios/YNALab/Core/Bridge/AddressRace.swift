import Foundation

/// Asks all the addresses, the best ones a moment earlier; the first valid answer wins.
enum AddressRace {
    static func run(_ list: [PCAddress], stagger: Duration = .milliseconds(250),
                    probe: @escaping @Sendable (PCAddress) async -> HealthInfo?) async -> (address: PCAddress, health: HealthInfo)? {
        await withTaskGroup(of: (PCAddress, HealthInfo)?.self) { group in
            for (i, address) in list.enumerated() {
                group.addTask {
                    try? await Task.sleep(for: stagger * i)
                    guard !Task.isCancelled, let health = await probe(address) else { return nil }
                    return (address, health)
                }
            }
            for await answer in group {
                if let answer {
                    group.cancelAll()
                    return (address: answer.0, health: answer.1)
                }
            }
            return nil
        }
    }
}
