import Foundation
import Security

/// 凭据只存本机 Keychain，绝不写进代码/仓库，也不经聊天发送。
enum CredentialStore {
    private static let service = "com.zhi.xiaozhilock.credentials"

    static func save(_ value: String, key: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load(key: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else { return "" }
        return value
    }

    static func clearAll() {
        for key in ["accessID", "accessSecret", "deviceID"] {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: key
            ]
            SecItemDelete(query as CFDictionary)
        }
    }
}

/// 打码工具：截图时不露敏感字段
enum Mask {
    static func middle(_ s: String, keep: Int = 4) -> String {
        guard s.count > keep * 2 else { return s.isEmpty ? "（未填）" : "••••" }
        return String(s.prefix(keep)) + "••••" + String(s.suffix(keep))
    }

    /// 递归打码 JSON 里的敏感键
    static func redactJSON(_ obj: Any) -> Any {
        let sensitive = ["access_token", "refresh_token", "secret", "password",
                         "ticket", "uid", "device_id", "id", "uuid", "local_key",
                         "auth_key", "url", "webrtc", "moto_id", "p2p_id",
                         "session", "token"]
        if let dict = obj as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict {
                if sensitive.contains(where: { k.lowercased().contains($0) }),
                   let str = v as? String, !str.isEmpty {
                    out[k] = middle(str, keep: 3)
                } else {
                    out[k] = redactJSON(v)
                }
            }
            return out
        }
        if let arr = obj as? [Any] { return arr.map { redactJSON($0) } }
        return obj
    }

    static func prettyJSON(_ obj: Any) -> String {
        let redacted = redactJSON(obj)
        guard JSONSerialization.isValidJSONObject(redacted),
              let data = try? JSONSerialization.data(withJSONObject: redacted,
                                                     options: [.prettyPrinted, .sortedKeys]),
              let s = String(data: data, encoding: .utf8) else {
            return String(describing: redacted)
        }
        return s.count > 3000 ? String(s.prefix(3000)) + "\n…（已截断）" : s
    }
}
