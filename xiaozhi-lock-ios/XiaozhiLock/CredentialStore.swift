import Foundation
import Security

/// 凭据只存本机 Keychain，绝不写进代码/仓库/UserDefaults，也不经聊天发送。
/// 第十九版修丢凭据：旧版保存是「先删后加」且吞掉 SecItemAdd 的错误码，
/// 一旦添加失败（如签名团队变化导致 -34018），旧值已被删掉、界面只显示未填。
/// 新版：优先 SecItemUpdate 原地更新，查不到才 Add；所有状态码如实回传显示；
/// 读取时逐个试历史 service/account 变体与同步项，找到后迁移回当前 service。
enum CredentialStore {
    private static let service = "com.zhi.xiaozhilock.credentials"

    /// 历史上可能用过的 service 变体（当前在最前）。
    /// 注：经仓库历史核实，第一版起 service/account 从未改过，
    /// 变体迁移是兜底（防签名/恢复等场景下条目挂在别的 service 下）。
    private static let serviceVariants = [
        "com.zhi.xiaozhilock.credentials",
        "com.zhi.xiaozhilock",
        "xiaozhilock.credentials",
        "xiaozhilock"
    ]

    /// 每个 key 的历史 account 变体（当前在最前）。
    private static func accountVariants(for key: String) -> [String] {
        switch key {
        case "accessID": return ["accessID", "access_id", "accessId", "client_id", "clientID"]
        case "accessSecret": return ["accessSecret", "access_secret", "access_secret_key", "secret"]
        case "deviceID": return ["deviceID", "device_id", "deviceId"]
        default: return [key]
        }
    }

    struct LoadResult {
        var value: String
        var status: OSStatus   // 当前 service/account 的原始状态码
        var migratedFrom: String? = nil
    }

    private static func query(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            // 同步/非同步条目都查，避免条目被标同步后查不到
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
        ]
    }

    private static func copy(service: String, account: String) -> (OSStatus, String?) {
        var q = query(service: service, account: account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty
        else { return (status, nil) }
        return (status, value)
    }

    /// 读取：先当前 service/account；查不到再逐个试历史变体，
    /// 找到非空值就迁移回当前 service/account 再返回。
    static func loadDetailed(key: String) -> LoadResult {
        let (status, value) = copy(service: service, account: key)
        if let value { return LoadResult(value: value, status: status) }

        for svc in serviceVariants {
            for acct in accountVariants(for: key) where !(svc == service && acct == key) {
                if let found = copy(service: svc, account: acct).1 {
                    _ = save(found, key: key)
                    return LoadResult(value: found, status: status,
                                      migratedFrom: "\(svc)/\(acct)")
                }
            }
        }
        // 最后兜底：只按 account 查（不带 service），命中且 service 含 lock 才认，
        // 避免误认其他 App 的同名条目（同 access group 内才查得到）。
        for acct in accountVariants(for: key) {
            var q: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccount as String: acct,
                kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
                kSecReturnData as String: true,
                kSecReturnAttributes as String: true,
                kSecMatchLimit as String: kSecMatchLimitAll
            ]
            q[kSecAttrService as String] = nil
            var items: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &items) == errSecSuccess,
                  let list = items as? [[String: Any]] else { continue }
            for entry in list {
                let svc = (entry[kSecAttrService as String] as? String) ?? ""
                guard svc.lowercased().contains("lock"),
                      let data = entry[kSecValueData as String] as? Data,
                      let found = String(data: data, encoding: .utf8), !found.isEmpty
                else { continue }
                _ = save(found, key: key)
                return LoadResult(value: found, status: status,
                                  migratedFrom: "\(svc)/\(acct)")
            }
        }
        return LoadResult(value: "", status: status)
    }

    static func load(key: String) -> String { loadDetailed(key: key).value }

    /// 保存：原地更新优先，查不到才添加；绝不先删后加。
    /// 空值直接拒绝，绝不覆盖已有值。返回状态码供界面如实显示。
    @discardableResult
    static func save(_ value: String, key: String) -> OSStatus {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return errSecParam }
        let data = Data(trimmed.utf8)
        let base = query(service: service, account: key)
        let updateAttrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(base as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecSuccess { return updateStatus }
        if updateStatus != errSecItemNotFound { return updateStatus }
        var add = base
        add[kSecAttrSynchronizable as String] = nil  // Any 只用于查询，添加时不能带
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil)
    }

    static func clearAll() {
        for key in ["accessID", "accessSecret", "deviceID"] {
            for svc in serviceVariants {
                for acct in accountVariants(for: key) {
                    SecItemDelete(query(service: svc, account: acct) as CFDictionary)
                }
            }
        }
    }

    /// 状态码转人话（设置页显示，可截图）
    static func describe(_ status: OSStatus) -> String {
        switch status {
        case errSecSuccess: return "正常"
        case errSecItemNotFound: return "未找到（\(status)）"
        case errSecMissingEntitlement: return "无 Keychain 权限（\(status)，多为签名团队变化）"
        case errSecInteractionNotAllowed: return "设备未解锁（\(status)）"
        case errSecAuthFailed: return "鉴权失败（\(status)）"
        default: return "错误码 \(status)"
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
