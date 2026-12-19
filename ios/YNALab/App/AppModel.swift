import Foundation
import Observation
import UIKit

/// App-wide state: where the PC is, whether it answers, and which full-screen moment is showing.
@MainActor
@Observable
final class AppModel {
    enum Overlay: Equatable {
        case incomingAlarmCall(caller: String)
        case morningCall(caller: String)
        case claudeCall(CallKind)
    }

    var host: String {
        didSet { UserDefaults.standard.set(host, forKey: "bridgeHost") }
    }
    private(set) var token: String?
    var online = false
    var latencyMs: Int?
    var pcName: String?
    var needsPairing: Bool { token == nil || host.isEmpty }
    var overlay: Overlay?

    @ObservationIgnored private var pollTask: Task<Void, Never>?

    init() {
        host = UserDefaults.standard.string(forKey: "bridgeHost") ?? ""
        token = Keychain.read("token")
    }

    var client: BridgeClient { BridgeClient(host: host, token: token) }

    func paired(token: String) {
        self.token = token
        Keychain.write(token, "token")
        startPolling()
    }

    func forgetPairing() {
        token = nil
        Keychain.write(nil, "token")
        online = false
    }

    /// Any request can report a revoked token: go back to pairing.
    func report(_ error: Error) {
        if let e = error as? BridgeError {
            if e == .unauthorized { forgetPairing() }
            if e == .offline { online = false }
        }
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkHealth()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func checkHealth() async {
        guard !host.isEmpty else { online = false; return }
        let started = Date()
        do {
            let info = try await client.health()
            latencyMs = Int(Date().timeIntervalSince(started) * 1000)
            pcName = info.hostname
            online = true
        } catch {
            online = false
            latencyMs = nil
        }
    }

    /// Set by the alarm's "Rispondi" button (AnswerCallIntent) while the app may not be running.
    func consumePendingAnsweredAlarm() {
        let defaults = UserDefaults.standard
        if let caller = defaults.string(forKey: "pendingAnsweredAlarm") {
            defaults.removeObject(forKey: "pendingAnsweredAlarm")
            overlay = .morningCall(caller: caller)
        }
    }

    static var deviceName: String { UIDevice.current.name }
}
