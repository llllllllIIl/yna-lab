import Foundation

/// Where a PC answers, reduced to something from which a URL can always be built.
struct HostAddress: Hashable, Codable, Sendable {
    static let defaultPort = 8765

    /// "192.168.1.20", "pc-casa", "pc-casa.local", "fd7a::1" (no brackets).
    let host: String
    var port = HostAddress.defaultPort

    /// What the user typed or a QR code contained: scheme, path, port, brackets and spaces around are accepted.
    static func parse(_ text: String) -> HostAddress? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        s = String(s.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
        if let at = s.lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        var port = defaultPort
        if s.hasPrefix("[") {
            guard let end = s.firstIndex(of: "]") else { return nil }
            let rest = s[s.index(after: end)...]
            if rest.hasPrefix(":") {
                guard let p = Int(rest.dropFirst()) else { return nil }
                port = p
            } else if !rest.isEmpty {
                return nil
            }
            s = String(s[s.index(after: s.startIndex)..<end])
        } else if s.filter({ $0 == ":" }).count == 1, let colon = s.firstIndex(of: ":") {
            guard let p = Int(s[s.index(after: colon)...]) else { return nil }
            port = p
            s = String(s[..<colon])
        }
        guard (1...65535).contains(port), !s.isEmpty, s.count <= 253 else { return nil }
        let letters = s.contains(":") ? "0123456789abcdef:." : "abcdefghijklmnopqrstuvwxyz0123456789-."
        let allowed = CharacterSet(charactersIn: letters)
        guard s.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return HostAddress(host: s, port: port)
    }

    func url(scheme: String = "http", _ path: String, _ query: [URLQueryItem] = []) -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = host.contains(":") ? "[\(host)]" : host
        c.port = port
        c.path = path
        if !query.isEmpty { c.queryItems = query }
        // URLComponents leaves "+" as it is, but servers read it as a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url
    }
}

/// One of the addresses of the paired PC: at home, on the iPhone's hotspot, through Tailscale.
struct PCAddress: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case lan, hotspot, mdns, tailscale, manual

        init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .manual
        }

        /// How the user would call it.
        var label: String {
            switch self {
            case .lan, .mdns: "Rete di casa"
            case .hotspot: "Hotspot dell'iPhone"
            case .tailscale: "Tailscale"
            case .manual: "Scritto a mano"
            }
        }

        /// The link is surely fast enough for uncompressed sound and large pictures. An address typed by hand can be
        /// a Tailscale name: it does not count until the PC says what it is.
        var isLocal: Bool { self != .tailscale && self != .manual }
    }

    var address: HostAddress
    var kind: Kind
    var lastOK: Date?

    /// Best first: the one that answered last, then by kind.
    static func ranked(_ list: [PCAddress]) -> [PCAddress] {
        let order: [Kind] = [.lan, .hotspot, .mdns, .tailscale, .manual]
        return list.sorted {
            let a = $0.lastOK ?? .distantPast, b = $1.lastOK ?? .distantPast
            if a != b { return a > b }
            return order.firstIndex(of: $0.kind)! < order.firstIndex(of: $1.kind)!
        }
    }

    /// Worth a try although the PC already answers at `current`: Tailscale works at home too, but the home network is faster.
    static func faster(than current: PCAddress, in list: [PCAddress]) -> [PCAddress] {
        current.kind.isLocal ? [] : ranked(list.filter { $0.kind.isLocal && $0.address != current.address })
    }

    /// Adds what the PC says about itself. Addresses typed by hand stay; the others are forgotten after 60 silent days.
    static func merge(_ known: [PCAddress], with fresh: [PCAddress], now: Date) -> [PCAddress] {
        var out = known.filter { $0.kind == .manual || now.timeIntervalSince($0.lastOK ?? now) < 60 * 86_400 }
        for a in fresh {
            if let i = out.firstIndex(where: { $0.address == a.address }) { out[i].kind = a.kind }
            else { out.append(a) }
        }
        return out
    }
}
