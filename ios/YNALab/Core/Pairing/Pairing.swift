import Observation
import UIKit

/// Joining a PC: its code framed by the camera or typed, a confirmation, the answer.
@MainActor
@Observable
final class Pairing {
    enum Step: Equatable {
        case reading
        /// Read, or opened from the camera app or from a web page: nothing happens before the user's yes.
        case found(PairingLink)
        case joined(name: String)
    }

    enum Problem: Equatable {
        case code(String), address(String), localNetwork, other(String)

        var text: String {
            switch self {
            case .code(let text), .address(let text), .other(let text): text
            case .localNetwork: "L'app non può usare la rete di casa. Attiva «Rete locale» per YNA Lab nelle impostazioni dell'iPhone."
            }
        }
    }

    private(set) var step = Step.reading
    private(set) var isJoining = false
    private(set) var problem: Problem?
    /// A code that is not of YNA Lab is in front of the camera.
    private(set) var sawAnotherCode = false

    var address = "" {
        didSet { if address != oldValue { problem = nil } }
    }
    /// Only digits, at most six; the sixth starts the pairing.
    var code = "" {
        didSet {
            let digits = Self.digits(code)
            if digits != code { code = digits }
            guard code != oldValue else { return }
            if !code.isEmpty { problem = nil }
            if code.count == 6, oldValue.count < 6, !address.isEmpty { joinTyped() }
        }
    }
    var canJoin: Bool { !address.trimmingCharacters(in: .whitespaces).isEmpty && code.count == 6 }

    @ObservationIgnored private let pair: (_ hosts: [HostAddress], _ code: String, _ id: String?) async throws -> String
    @ObservationIgnored private var work: Task<Void, Never>?

    /// `pair` gives back the name of the PC.
    init(address: String = "", pair: @escaping (_ hosts: [HostAddress], _ code: String, _ id: String?) async throws -> String) {
        self.pair = pair
        self.address = address
    }

    convenience init(connection: Connection) {
        self.init(address: connection.addresses.first { $0.kind == .manual }?.address.host ?? connection.addresses.first?.address.host ?? "") { hosts, code, id in
            try await connection.pair(hosts: hosts, code: code, expectedID: id, deviceName: DeviceName.current)
            return connection.pcName ?? "PC"
        }
    }

    static func digits(_ text: String) -> String { String(text.filter { $0.isASCII && $0.isNumber }.prefix(6)) }

    // MARK: Steps

    func read(_ link: PairingLink) {
        guard !isJoining else { return }
        problem = nil
        sawAnotherCode = false
        step = .found(link)
    }

    func readAnotherCode() { if step == .reading { sawAnotherCode = true } }

    func readAgain() {
        work?.cancel()
        isJoining = false
        problem = nil
        step = .reading
    }

    func joinFound() {
        guard case .found(let link) = step else { return }
        join(link.hosts, link.code, link.id)
    }

    func joinTyped() {
        guard canJoin else { return }
        guard let host = HostAddress.parse(address) else {
            problem = .address("Questo indirizzo non è scritto bene. Un esempio: 192.168.1.20")
            return
        }
        join([host], code, nil)
    }

    private func join(_ hosts: [HostAddress], _ code: String, _ id: String?) {
        guard !isJoining else { return }
        isJoining = true
        problem = nil
        work = Task {
            do {
                let name = try await twice { try await self.pair(hosts, code, id) }
                guard !Task.isCancelled else { return }
                isJoining = false
                step = .joined(name: name)
                Haptics.success()
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                isJoining = false
                problem = Self.problem(of: error)
                Haptics.warning()
            }
        }
    }

    /// The first time iOS asks whether the app can use the local network, and the PC is out of reach until the answer.
    private func twice(_ action: () async throws -> String) async throws -> String {
        do {
            return try await action()
        } catch let error as BridgeError where error == .offline || error == .localNetworkDenied {
            guard UIApplication.shared.applicationState != .active else { throw error }
            while UIApplication.shared.applicationState != .active { try await Task.sleep(for: .milliseconds(200)) }
            return try await action()
        }
    }

    static func problem(of error: Error) -> Problem {
        switch error as? BridgeError {
        case .wrongCode: .code(BridgeError.wrongCode.message)
        case .offline: .address("PC non raggiungibile. Controlla l'indirizzo e che YNA Lab sia aperto sul PC.")
        case .localNetworkDenied: .localNetwork
        case let error?: .other(error.message)
        case nil: .other("L'iPhone non è riuscito a salvare il collegamento. Riprova.")
        }
    }
}

/// How the PC tells this phone from another one: since iOS 16 the name alone is just "iPhone".
enum DeviceName {
    @MainActor static var current: String {
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(UIDevice.current.name) (\(model))"
    }
}
