import Foundation

/// The content of the QR code on the PC: ynalab://pair?v=1&id=…&name=…&code=123456&p=8765&h=…&h=…
struct PairingLink: Equatable, Sendable {
    let id: String
    let name: String
    let code: String
    let hosts: [HostAddress]

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "ynalab", url.host() == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func one(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard one("v") == "1", let id = one("id"), !id.isEmpty, let code = one("code"),
              code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let port = one("p") ?? String(HostAddress.defaultPort)
        let hosts = items.filter { $0.name == "h" }.prefix(6).compactMap { item in
            item.value.flatMap { HostAddress.parse($0.contains(":") ? "[\($0)]:\(port)" : "\($0):\(port)") }
        }
        guard !hosts.isEmpty else { return nil }
        self.id = id
        self.name = String((one("name") ?? "PC").prefix(40))
        self.code = code
        self.hosts = hosts
    }

    init?(text: String) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(url)
    }
}
