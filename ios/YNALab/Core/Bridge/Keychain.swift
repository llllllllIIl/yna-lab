import Foundation
import Security

/// The pairing token lives in the Keychain, never in UserDefaults.
enum Keychain {
    enum Value: Equatable {
        case found(String)
        case missing
        /// The phone was restarted and never unlocked since: wait, do not ask to pair again.
        case locked
        case failed(OSStatus)
    }

    struct Failure: Error { let status: OSStatus }

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.ynalab.bridge",
         kSecAttrAccount as String: account]
    }

    static func load(_ account: String) -> Value {
        var query = base(account)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &item) {
        case errSecSuccess:
            guard let data = item as? Data, let text = String(data: data, encoding: .utf8) else { return .missing }
            return .found(text)
        case errSecItemNotFound: return .missing
        case errSecInteractionNotAllowed: return .locked
        case let status: return .failed(status)
        }
    }

    /// Updates first, adds if missing: the old value survives a failed write.
    static func save(_ value: String, _ account: String) throws {
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8),
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        var status = SecItemUpdate(base(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(base(account).merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func delete(_ account: String) {
        SecItemDelete(base(account) as CFDictionary)
    }
}
