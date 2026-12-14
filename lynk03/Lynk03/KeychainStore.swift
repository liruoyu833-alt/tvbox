import Foundation
import Security

/// 钥匙串存储：凭据只留在本机。
enum KeychainStore {
    private static let service = "com.zhi.lynk03"

    static func save(_ data: Data, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

extension LynkCredentials {
    private static let account = "credentials"

    static func load() -> LynkCredentials {
        guard let data = KeychainStore.load(account: account),
              let decoded = try? JSONDecoder().decode(LynkCredentials.self, from: data)
        else { return LynkCredentials() }
        return decoded
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            KeychainStore.save(data, account: Self.account)
        }
    }

    static func clear() {
        KeychainStore.delete(account: account)
    }
}
