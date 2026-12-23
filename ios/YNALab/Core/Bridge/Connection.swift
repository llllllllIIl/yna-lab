import Foundation
import Network
import Observation

/// The only place that knows where the PC is and whether it answers. The user pairs once; at home, on the
/// iPhone's hotspot or through Tailscale the app finds the address that works by itself.
@MainActor
@Observable
final class Connection {
    enum State: Equatable {
        /// This phone was never paired.
        case unpaired
        /// First search after the start.
        case searching
        case online
        /// It answered a moment ago: keep showing what is on screen.
        case reconnecting
        case offline(since: Date)
        /// The PC answers but does not know this phone any more.
        case needsRepair
        /// The PC still runs version 1 of the program.
        case outdatedPC
    }

    private(set) var state: State = .searching
    private(set) var pcName: String?
    private(set) var pcVersion: String?
    private(set) var latencyMs: Int?
    private(set) var addresses: [PCAddress] = []
    private(set) var current: PCAddress?
    /// iOS refused the Local Network permission.
    private(set) var localNetworkDenied = false

    var isOnline: Bool { state == .online }
    var isPaired: Bool { state != .unpaired }
    /// When the PC answered for the last time.
    var lastSeen: Date? { addresses.compactMap(\.lastOK).max() }

    /// Always usable: when the PC is not there, requests fail as offline.
    var client: BridgeClient {
        BridgeClient(address: (current ?? addresses.first)?.address ?? HostAddress(host: "pc.invalid"), token: token)
    }

    @ObservationIgnored private var token: String?
    @ObservationIgnored private var pcID: String?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var learned = false
    /// The network may be another one: a faster address is looked for once.
    @ObservationIgnored private var looksForFaster = true
    @ObservationIgnored private var inFront = true
    @ObservationIgnored private var keepAlive = false
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var lastPath = ""
    @ObservationIgnored private var pathChange: Task<Void, Never>?
    @ObservationIgnored private var changed: [@MainActor (State) -> Void] = []

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let probe: @Sendable (PCAddress) async -> HealthInfo?

    private enum Key {
        static let host = "bridgeHost", addresses = "bridgeAddresses", id = "bridgeID", name = "bridgeName", token = "token"
    }

    init(defaults: UserDefaults = .standard, probe: (@Sendable (PCAddress) async -> HealthInfo?)? = nil) {
        self.defaults = defaults
        self.probe = probe ?? { address in try? await BridgeClient(address: address.address, token: nil).health() }
        if LaunchOptions.demo {
            if LaunchOptions.pc == "none" {
                state = .unpaired
                return
            }
            let isOff = LaunchOptions.pc == "off"
            token = "demo"
            pcName = "PC-Casa"
            addresses = [PCAddress(address: HostAddress(host: "127.0.0.1", port: isOff ? 9 : 8765), kind: .lan,
                                   lastOK: isOff ? Now.date.addingTimeInterval(-3 * 3600) : nil)]
            return
        }
        addresses = Self.savedAddresses(defaults)
        pcID = defaults.string(forKey: Key.id)
        pcName = defaults.string(forKey: Key.name)
        readToken()
    }

    /// Version 1 knew one address, saved exactly as it was typed.
    static func savedAddresses(_ defaults: UserDefaults) -> [PCAddress] {
        if let data = defaults.data(forKey: Key.addresses), let list = try? JSONDecoder().decode([PCAddress].self, from: data), !list.isEmpty {
            return list
        }
        return HostAddress.parse(defaults.string(forKey: Key.host) ?? "").map { [PCAddress(address: $0, kind: .manual)] } ?? []
    }

    private func readToken() {
        switch Keychain.load(Key.token) {
        case .found(let value):
            token = value
            if addresses.isEmpty { state = .needsRepair }
        case .missing: state = .unpaired
        case .locked, .failed: state = .searching // read again when the phone is unlocked
        }
    }

    // MARK: Life

    func onChange(_ action: @escaping @MainActor (State) -> Void) { changed.append(action) }

    func start() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let summary = "\(path.status) \(path.availableInterfaces.map(\.name))"
            Task { @MainActor in self?.pathBecame(summary) }
        }
        monitor.start(queue: DispatchQueue(label: "ynalab.path"))
        pathMonitor = monitor
        kick()
    }

    func becameActive() {
        inFront = true
        looksForFaster = true
        kick()
    }

    /// `keepAlive`: the PC's sound or a call goes on in the background.
    func wentToBackground(keepAlive: Bool) {
        inFront = false
        self.keepAlive = keepAlive
        if !keepAlive { loop?.cancel() }
    }

    /// Looks for the PC now.
    func kick() {
        if token == nil, case .found(let value) = Keychain.load(Key.token) { token = value }
        guard token != nil, !addresses.isEmpty, state != .unpaired else { return }
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let wait = await self.lookOnce()
                try? await Task.sleep(for: wait)
            }
        }
    }

    /// Any request can report what went wrong; whether the PC is really away is decided here.
    func report(_ error: Error) {
        switch error as? BridgeError {
        case .unauthorized: set(.needsRepair)
        case .localNetworkDenied:
            localNetworkDenied = true
            kick()
        case .offline where state == .online: kick()
        default: break
        }
    }

    private func pathBecame(_ summary: String) {
        guard summary != lastPath else { return }
        let first = lastPath.isEmpty
        lastPath = summary
        guard !first else { return }
        pathChange?.cancel()
        pathChange = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.looksForFaster = true
            self?.kick()
        }
    }

    // MARK: Search

    private func lookOnce() async -> Duration {
        let started = ContinuousClock.now
        if let current, let health = await probe(current), isMyPC(health) {
            latencyMs = Int((ContinuousClock.now - started) / .milliseconds(1))
            await found(current, health)
            await goFaster()
            return inFront ? .seconds(10) : .seconds(30)
        }
        guard !Task.isCancelled else { return .seconds(1) }
        let winner = await race(PCAddress.ranked(addresses), id: pcID)
        guard !Task.isCancelled else { return .seconds(1) }
        if let winner {
            latencyMs = nil
            await found(winner.address, winner.health)
            return .seconds(2)
        }
        failures += 1
        latencyMs = nil
        if state != .needsRepair {
            switch state {
            case .offline: break
            case .online: set(.reconnecting)
            default: if failures >= 2 { set(.offline(since: Date())) }
            }
        }
        return .seconds([1, 2, 4, 8, 15, 30][min(failures, 6) - 1])
    }

    private func race(_ list: [PCAddress], id: String?) async -> (address: PCAddress, health: HealthInfo)? {
        let probe = self.probe
        return await AddressRace.run(list) { address in
            guard let health = await probe(address), Self.matches(health, id: id) else { return nil }
            return health
        }
    }

    private func goFaster() async {
        guard looksForFaster, state == .online, let current else { return }
        looksForFaster = false
        guard let winner = await race(PCAddress.faster(than: current, in: addresses), id: pcID), !Task.isCancelled else { return }
        latencyMs = nil
        await found(winner.address, winner.health)
    }

    private func isMyPC(_ health: HealthInfo) -> Bool { Self.matches(health, id: pcID) }

    /// Another device can have got the same address: the token goes only to the paired PC.
    private nonisolated static func matches(_ health: HealthInfo, id: String?) -> Bool {
        guard health.name == "YNA Lab" else { return false }
        guard let id, let other = health.id else { return true }
        return id == other
    }

    private func found(_ address: PCAddress, _ health: HealthInfo) async {
        failures = 0
        localNetworkDenied = false
        if let i = addresses.firstIndex(where: { $0.address == address.address }) { addresses[i].lastOK = Date() }
        if current?.address != address.address {
            current = address
            PhoneLog.info(.net, "PC found", ["kind": address.kind.rawValue])
        }
        pcName = health.hostname ?? pcName
        pcVersion = health.version
        guard health.isUpToDate else { return set(.outdatedPC) }
        if pcID == nil { pcID = health.id }
        if !learned || state != .online { await learnAddresses() }
        save()
        if state != .needsRepair { set(.online) }
    }

    /// Also the proof that the PC still knows this phone.
    private func learnAddresses() async {
        do {
            let network = try await client.network()
            learned = true
            addresses = PCAddress.merge(addresses, with: network.pcAddresses, now: Date())
            if state == .needsRepair { state = .reconnecting }
        } catch BridgeError.unauthorized {
            set(.needsRepair)
        } catch {}
    }

    private func set(_ new: State) {
        guard state != new else { return }
        PhoneLog.info(.net, "state \(new)")
        state = new
        changed.forEach { $0(new) }
    }

    private func save() {
        guard !LaunchOptions.demo else { return }
        defaults.set(try? JSONEncoder().encode(addresses), forKey: Key.addresses)
        defaults.set(pcID, forKey: Key.id)
        defaults.set(pcName, forKey: Key.name)
        if let current { defaults.set(current.address.host, forKey: Key.host) } // version 1 reads this one
    }

    // MARK: Pairing

    /// Tries the addresses, then exchanges the code for the token. The old pairing survives a failure.
    func pair(hosts: [HostAddress], code: String, expectedID: String?, deviceName: String) async throws {
        let list = hosts.map { PCAddress(address: $0, kind: .manual) }
        guard let winner = await race(list, id: expectedID) else {
            try Task.checkCancellation()
            // The race only knows that nobody answered: iOS may not let the app out.
            if let first = list.first { _ = try await BridgeClient(address: first.address, token: nil).health() }
            throw BridgeError.offline
        }
        guard winner.health.isUpToDate else { throw BridgeError.refused("Sul PC c'è una versione vecchia del programma: aggiornalo e riprova.") }
        let answer = try await BridgeClient(address: winner.address.address, token: nil).pair(code: code, deviceName: deviceName)
        if !LaunchOptions.demo { try Keychain.save(answer.token, Key.token) }
        token = answer.token
        pcID = answer.id ?? winner.health.id
        pcName = answer.name ?? winner.health.hostname
        addresses = [winner.address] + list.filter { $0.address != winner.address.address }
        current = winner.address
        learned = false
        looksForFaster = true
        localNetworkDenied = false
        failures = 0
        save()
        PhoneLog.info(.net, "paired")
        set(.reconnecting)
        kick()
    }

    func addAddress(_ address: HostAddress) {
        guard !addresses.contains(where: { $0.address == address }) else { return }
        addresses.append(PCAddress(address: address, kind: .manual))
        save()
        kick()
    }

    func removeAddress(_ address: PCAddress) {
        addresses.removeAll { $0.address == address.address }
        if current?.address == address.address { current = nil }
        save()
        kick()
    }

    func forget() {
        loop?.cancel()
        if !LaunchOptions.demo { Keychain.delete(Key.token) }
        for key in [Key.host, Key.addresses, Key.id, Key.name] { defaults.removeObject(forKey: key) }
        token = nil
        pcID = nil
        pcName = nil
        addresses = []
        current = nil
        learned = false
        set(.unpaired)
    }
}
