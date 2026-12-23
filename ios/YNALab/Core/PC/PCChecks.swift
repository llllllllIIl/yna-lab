import Foundation
import Network

/// What the phone can find out by itself when the PC does not answer.
struct PCChecks: Equatable, Sendable {
    /// Something answers at the PC's address, even if only to refuse.
    var isOn = false
    /// The program is there, but it does not answer as it should.
    var isStuck = false
    var isSameNetwork = false

    static func look(at addresses: [PCAddress]) async -> PCChecks {
        var checks = PCChecks()
        let mine = networks()
        checks.isSameNetwork = addresses.contains { isReachable($0.address.host, from: mine) }
        await withTaskGroup(of: Door.self) { group in
            for address in addresses.prefix(4) { group.addTask { await knock(address.address) } }
            for await door in group where door != .silent {
                checks.isOn = true
                checks.isSameNetwork = true
                if door == .open { checks.isStuck = true }
            }
        }
        return checks
    }

    // MARK: Network

    /// An IPv4 network this phone is part of.
    struct Net: Equatable, Sendable {
        let address: UInt32
        let mask: UInt32
    }

    /// True when the PC's address belongs to one of the networks of the phone, or both are on Tailscale.
    static func isReachable(_ host: String, from nets: [Net]) -> Bool {
        guard let pc = ipv4(host) else { return false }
        let tailscale = Net(address: 100 << 24 | 64 << 16, mask: 0xFFC0_0000)
        func isIn(_ address: UInt32, _ net: Net) -> Bool { address & net.mask == net.address & net.mask }
        if isIn(pc, tailscale) { return nets.contains { isIn($0.address, tailscale) } }
        return nets.contains { $0.mask != 0 && $0.mask != .max && isIn(pc, $0) }
    }

    static func ipv4(_ text: String) -> UInt32? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var address: UInt32 = 0
        for part in parts {
            guard let byte = UInt8(part) else { return nil }
            address = address << 8 | UInt32(byte)
        }
        return address
    }

    private static func networks() -> [Net] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var found: [Net] = []
        var next = first
        while let item = next?.pointee {
            next = item.ifa_next
            let flags = Int32(item.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let address = item.ifa_addr, let mask = item.ifa_netmask,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }
            found.append(Net(address: number(address), mask: number(mask)))
        }
        return found
    }

    private static func number(_ address: UnsafeMutablePointer<sockaddr>) -> UInt32 {
        address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
    }

    // MARK: Door

    private enum Door: Sendable { case open, refused, silent }

    private static func knock(_ address: HostAddress) async -> Door {
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: address.port)) else { return .silent }
        let connection = NWConnection(host: NWEndpoint.Host(address.host), port: port, using: .tcp)
        let answers = AsyncStream<Door> { answer in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: answer.yield(.open)
                case .waiting(.posix(.ECONNREFUSED)), .failed(.posix(.ECONNREFUSED)): answer.yield(.refused)
                case .failed, .cancelled: answer.yield(.silent)
                default: break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) { answer.yield(.silent) }
        }
        defer { connection.cancel() }
        for await door in answers { return door }
        return .silent
    }
}
