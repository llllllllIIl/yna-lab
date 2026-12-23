import Foundation
import Observation
import UIKit

/// A newer version of the app, as the source of AltStore tells it. The app never installs anything by itself.
@MainActor
@Observable
final class Updates {
    struct Update: Equatable, Sendable {
        let version: String
        let notes: String
    }

    enum Check: Equatable { case never, running, done, failed }

    private(set) var available: Update?
    private(set) var check = Check.never
    /// When the signature of a free Apple ID ends: after that the app does not open until AltStore signs it again.
    let signedUntil: Date?

    nonisolated static let source = URL(string: "https://raw.githubusercontent.com/llllllllIIl/yna-lab/altstore/apps.json")!
    private static let pace: TimeInterval = 6 * 3600
    private static let key = "updateChecked", found = "updateSource"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let build: Int
    @ObservationIgnored private let load: @Sendable (URL) async throws -> Data

    init(defaults: UserDefaults = .standard, build: Int = AppInfo.build, load: (@Sendable (URL) async throws -> Data)? = nil) {
        self.defaults = defaults
        self.build = build
        self.load = load ?? { url in
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return data
        }
        signedUntil = LaunchOptions.demo ? Now.date.addingTimeInterval(5.2 * 86_400) : Signature.end()
        // Between one look and the next the app may have been closed.
        available = defaults.data(forKey: Self.found).flatMap { Self.newer(in: $0, than: build) }
        if LaunchOptions.step == "update" { available = Update(version: "2.0.58", notes: "Le foto si aprono più in fretta e la chiamata riprende da sola quando cambia la rete.") }
    }

    /// At most every six hours; in silence.
    func lookNowAndThen() async {
        guard !LaunchOptions.demo, Date().timeIntervalSince(defaults.object(forKey: Self.key) as? Date ?? .distantPast) > Self.pace else { return }
        await look()
    }

    func look() async {
        guard check != .running else { return }
        check = .running
        do {
            let source = try await load(Self.source)
            available = Self.newer(in: source, than: build)
            defaults.set(source, forKey: Self.found)
            defaults.set(Date(), forKey: Self.key)
            check = .done
        } catch {
            check = .failed
        }
    }

    /// Whole days left before the app stops opening.
    func daysLeft(now: Date) -> Int? { signedUntil.map { max(0, Int(($0.timeIntervalSince(now) / 86_400).rounded(.down))) } }

    static func newer(in data: Data, than build: Int) -> Update? {
        struct Source: Decodable {
            struct App: Decodable { let versions: [Version] }
            struct Version: Decodable {
                let version: String
                let buildVersion: String
                let localizedDescription: String?
            }
            let apps: [App]
        }
        guard let newest = (try? JSONDecoder().decode(Source.self, from: data))?.apps.first?.versions.first,
              let number = Int(newest.buildVersion), number > build else { return nil }
        return Update(version: newest.version, notes: newest.localizedDescription ?? "")
    }

    // MARK: AltStore

    enum AltStorePage {
        /// The app's own page, where the update is installed.
        case app
        /// Adds the source, the first time.
        case source

        var url: URL {
            switch self {
            case .app: URL(string: "altstore-classic://viewApp?bundleID=com.ynalab.app")!
            case .source: URL(string: "altstore-classic://source?url=\(Updates.source.absoluteString)")!
            }
        }
    }

    /// False when AltStore is not on this iPhone.
    static func open(_ page: AltStorePage) async -> Bool { await UIApplication.shared.open(page.url) }
}

enum AppInfo {
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    static let build = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
}

/// The provisioning profile AltStore puts in the app.
enum Signature {
    static func end(_ bundle: Bundle = .main) -> Date? {
        bundle.url(forResource: "embedded", withExtension: "mobileprovision").flatMap { try? Data(contentsOf: $0) }.flatMap(end(in:))
    }

    /// The profile is a signed envelope: the property list is readable inside it.
    static func end(in profile: Data) -> Date? {
        guard let start = profile.range(of: Data("<?xml".utf8)), let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex) else { return nil }
        let list = try? PropertyListSerialization.propertyList(from: profile[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        return list?["ExpirationDate"] as? Date
    }
}
