import Foundation
import Security

/// Garde la clé de l'app (app_token) donnée par la Freebox, de façon sécurisée.
enum Keychain {
    private static let service = AppIdentity.id
    static let freeboxAccount = "freebox-app-token"
    static let agentAccount = "agent-token"

    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func save(_ value: String, account: String = freeboxAccount) {
        delete(account: account)
        var query = baseQuery(account)
        query[kSecValueData as String] = Data(value.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load(account: String = freeboxAccount) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String = freeboxAccount) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }
}
