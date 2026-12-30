import Foundation
import CryptoKit
import CommonCrypto
import UIKit
import CoreMedia

/// 涂鸦云 API 客户端（中国数据中心）。
/// 端点与签名均按涂鸦官方文档核实，出处见 README。
struct APIResult {
    var success: Bool
    var code: Int?
    var msg: String
    var result: Any?
    var raw: [String: Any]
    var httpStatus: Int

    var summaryLine: String {
        if success { return "成功" }
        let c = code.map { "错误码 \($0)" } ?? "HTTP \(httpStatus)"
        return "\(c)：\(msg)"
    }
}

final class TuyaClient {
    static let baseURL = "https://openapi.tuyacn.com"

    var accessID: String
    var accessSecret: String
    var deviceID: String

    private(set) var token: String = ""
    private(set) var uid: String = ""
    private var tokenExpiry: Date = .distantPast

    init(accessID: String, accessSecret: String, deviceID: String) {
        self.accessID = accessID
        self.accessSecret = accessSecret
        self.deviceID = deviceID
    }

    var hasCredentials: Bool {
        !accessID.isEmpty && !accessSecret.isEmpty && !deviceID.isEmpty
    }

    // MARK: - 签名（官方算法）
    // str = client_id + [access_token] + t + stringToSign
    // stringToSign = METHOD + "\n" + SHA256(body) + "\n" + "" + "\n" + path?sortedQuery
    // sign = HMAC-SHA256(str, secret) 大写十六进制

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func sign(method: String, pathWithQuery: String, body: Data?, useToken: Bool, t: String) -> String {
        let contentHash = sha256Hex(body ?? Data())
        let stringToSign = "\(method)\n\(contentHash)\n\n\(pathWithQuery)"
        let str = accessID + (useToken ? token : "") + t + stringToSign
        let key = SymmetricKey(data: Data(accessSecret.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(str.utf8), using: key)
        return mac.map { String(format: "%02X", $0) }.joined()
    }

    // MARK: - 通用请求

    /// query 拼法。涂鸦服务端按解码后的 query 验签（逗号实测同理）：
    /// 线上可百分号编码，但 stringToSign 里必须放原始值，%2F 进签名必 1004。
    enum QuerySignStyle {
        case rawWireRawSign          // 既有接口：线上原始、签名原始
        case encodedWireRawSign      // 第二十三版首选：线上编码、签名原始
        case encodedWireEncodedSign  // 旧拼法兜底
        var label: String {
            switch self {
            case .rawWireRawSign: return "线上原始/签名原始"
            case .encodedWireRawSign: return "线上编码/签名原始"
            case .encodedWireEncodedSign: return "线上编码/签名编码"
            }
        }
    }

    func request(method: String, path: String, query: [String: String] = [:],
                 body: [String: Any]? = nil, useToken: Bool = true,
                 querySignStyle: QuerySignStyle = .rawWireRawSign) async -> APIResult {
        if useToken {
            let tokenResult = await ensureToken()
            if !tokenResult.success { return tokenResult }
        }
        var pathWithQuery = path
        var signPathWithQuery = path
        if !query.isEmpty {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            func qs(encoded: Bool) -> String {
                query.keys.sorted().map { key in
                    let value = query[key] ?? ""
                    let shown = encoded
                        ? (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)
                        : value
                    return "\(key)=\(shown)"
                }.joined(separator: "&")
            }
            switch querySignStyle {
            case .rawWireRawSign:
                pathWithQuery += "?" + qs(encoded: false)
                signPathWithQuery = pathWithQuery
            case .encodedWireRawSign:
                pathWithQuery += "?" + qs(encoded: true)
                signPathWithQuery += "?" + qs(encoded: false)
            case .encodedWireEncodedSign:
                pathWithQuery += "?" + qs(encoded: true)
                signPathWithQuery = pathWithQuery
            }
        }
        guard let url = URL(string: Self.baseURL + pathWithQuery) else {
            return APIResult(success: false, code: nil, msg: "URL 无效", result: nil, raw: [:], httpStatus: 0)
        }
        var bodyData: Data? = nil
        if let body {
            bodyData = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        let t = String(Int(Date().timeIntervalSince1970 * 1000))
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue(accessID, forHTTPHeaderField: "client_id")
        req.setValue(sign(method: method, pathWithQuery: signPathWithQuery, body: bodyData, useToken: useToken, t: t),
                     forHTTPHeaderField: "sign")
        req.setValue("HMAC-SHA256", forHTTPHeaderField: "sign_method")
        req.setValue(t, forHTTPHeaderField: "t")
        req.setValue("zh", forHTTPHeaderField: "lang")
        if useToken { req.setValue(token, forHTTPHeaderField: "access_token") }
        if let bodyData {
            req.httpBody = bodyData
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let http = (response as? HTTPURLResponse)?.statusCode ?? 0
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let success = obj["success"] as? Bool ?? false
            let code = obj["code"] as? Int
            let msg = obj["msg"] as? String ?? (success ? "ok" : "无错误信息，HTTP \(http)")
            return APIResult(success: success, code: code, msg: msg,
                             result: obj["result"], raw: obj, httpStatus: http)
        } catch {
            return APIResult(success: false, code: nil,
                             msg: "网络错误：\(error.localizedDescription)",
                             result: nil, raw: [:], httpStatus: 0)
        }
    }

    // MARK: - Token

    func fetchToken() async -> APIResult {
        let r = await request(method: "GET", path: "/v1.0/token",
                              query: ["grant_type": "1"], useToken: false)
        if r.success, let result = r.result as? [String: Any] {
            token = result["access_token"] as? String ?? ""
            uid = result["uid"] as? String ?? ""
            // 文档字段名不一致：expire 与 expire_time 都兼容
            let expire = (result["expire_time"] as? Int) ?? (result["expire"] as? Int) ?? 7200
            tokenExpiry = Date().addingTimeInterval(TimeInterval(max(expire - 120, 60)))
        }
        return r
    }

    func ensureToken() async -> APIResult {
        if !token.isEmpty && Date() < tokenExpiry {
            return APIResult(success: true, code: nil, msg: "token 有效（缓存）",
                             result: nil, raw: [:], httpStatus: 200)
        }
        return await fetchToken()
    }

    // MARK: - 设备与门锁接口（官方端点）

    func deviceDetailV2() async -> APIResult {
        await request(method: "GET", path: "/v2.0/cloud/thing/\(deviceID)")
    }

    func deviceDetailV1() async -> APIResult {
        await request(method: "GET", path: "/v1.0/devices/\(deviceID)")
    }

    func deviceStatusDP() async -> APIResult {
        await request(method: "GET", path: "/v1.0/iot-03/devices/\(deviceID)/status")
    }

    func openLogs(pageNo: Int = 1, pageSize: Int = 20) async -> APIResult {
        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        let startMs = nowMs - 30 * 24 * 3600 * 1000
        return await request(method: "GET",
                             path: "/v1.1/devices/\(deviceID)/door-lock/open-logs",
                             query: ["page_no": "\(pageNo)", "page_size": "\(pageSize)",
                                     "start_time": "\(startMs)", "end_time": "\(nowMs)",
                                     "show_media_info": "true"])
    }

    /// 设备状态上报日志：查关锁等 DP 事件（open-logs 只有解锁记录）。
    /// GET /v1.0/iot-03/devices/{id}/report-logs，codes 逗号分隔（可空=全部），时间戳 13 位。
    /// 第四版带 codes=lock_record,closed_opened,open_close 查无锁门条，
    /// 第五版首页改不带 codes 全量拉取再本地识别，诊断探针统计 code 分布。
    func reportLogs(codes: String? = nil, days: Int = 30, size: Int = 100) async -> APIResult {
        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        let startMs = nowMs - days * 24 * 3600 * 1000
        var query = ["start_time": "\(startMs)", "end_time": "\(nowMs)",
                     "size": "\(size)"]
        if let codes, !codes.isEmpty { query["codes"] = codes }
        return await request(method: "GET",
                             path: "/v1.0/iot-03/devices/\(deviceID)/report-logs",
                             query: query)
    }

    func alarmLogs(pageNo: Int = 1, pageSize: Int = 20) async -> APIResult {
        await request(method: "GET",
                      path: "/v1.1/devices/\(deviceID)/door-lock/alarm-logs",
                      query: ["page_no": "\(pageNo)", "page_size": "\(pageSize)",
                              "show_media_info": "true"])
    }

    func remoteUnlocks() async -> APIResult {
        await request(method: "GET", path: "/v1.0/devices/\(deviceID)/door-lock/remote-unlocks")
    }

    func passwordTicket() async -> APIResult {
        await request(method: "POST", path: "/v1.0/devices/\(deviceID)/door-lock/password-ticket")
    }

    /// 免密远程开门（官方支持可视对讲 Wi-Fi 锁）。只能由用户二次确认后调用。
    func passwordFreeOpenDoor(ticketID: String) async -> APIResult {
        await request(method: "POST",
                      path: "/v1.0/devices/\(deviceID)/door-lock/password-free/open-door",
                      body: ["ticket_id": ticketID])
    }

    func webrtcConfigs() async -> APIResult {
        await request(method: "GET", path: "/v1.0/devices/\(deviceID)/webrtc-configs")
    }

    // MARK: - 视频云存储（官方 5 接口中的只读项；定位 IPC，门锁是否适用需实测）

    func cloudStorageSwitchQuery() async -> APIResult {
        await request(method: "POST",
                      path: "/v1.0/cloud/ipc/\(deviceID)/storage/switch/status/query")
    }

    func cloudStorageTimeline(hours: Int = 24) async -> APIResult {
        let end = Int(Date().timeIntervalSince1970)
        let start = end - hours * 3600
        return await request(method: "GET",
                             path: "/v1.0/users/\(uid)/devices/\(deviceID)/storage/stream/timeline",
                             query: ["time_g_t": "\(start)", "time_l_t": "\(end)"])
    }

    /// 门锁相册（legacy 文档，仅可视对讲 Wi-Fi 锁）。
    /// 官方请求参数只有 device_id，无日期/分页/type；query 仅供诊断探针试变体。
    func doorLockAlbums(query: [String: String] = [:]) async -> APIResult {
        await request(method: "GET",
                      path: "/v1.0/smart-lock/devices/\(deviceID)/albums-media",
                      query: query)
    }

    /// 最近封面图 file_type 1=远程开门 2=告警
    func latestMediaURL(fileType: Int = 2) async -> APIResult {
        await request(method: "GET",
                      path: "/v1.0/devices/\(deviceID)/door-lock/latest/media/url",
                      query: ["file_type": "\(fileType)"])
    }

    /// 官方签名媒体地址：裸 mediaPath 无签名直下 COS 必 403，
    /// 须先经此接口换 media_url（归档文档 door-lock/media/url）。
    func doorLockMediaURL(bucket: String, filePath: String,
                          mediaBucket: String, mediaPath: String,
                          style: QuerySignStyle = .encodedWireRawSign) async -> APIResult {
        await request(method: "GET",
                      path: "/v1.0/devices/\(deviceID)/door-lock/media/url",
                      query: ["bucket": bucket, "file_path": filePath,
                              "media_bucket": mediaBucket,
                              "media_path": mediaPath],
                      querySignStyle: style)
    }

    /// 确保拿到 uid（token 接口 result.uid）。为空时强制刷新 token 再取。
    /// 返回 uid（可能仍为空，调用方必须如实显示，不能假装走了带 uid 变体）。
    func ensureUID() async -> String {
        if !uid.isEmpty { return uid }
        _ = await fetchToken()
        return uid
    }

    /// 分配 HLS/RTSP 流地址，type 小写 hls/rtsp（按官方示例）。
    /// withUID=true 但 uid 为空时直接失败并说明，绝不静默退回无 uid 路径冒充。
    func allocateStream(type: String, withUID: Bool = false) async -> APIResult {
        if withUID && uid.isEmpty {
            return APIResult(success: false, code: nil,
                             msg: "uid 为空，未发带 uid 取流请求（token 接口没返回 uid）",
                             result: nil, raw: [:], httpStatus: 0)
        }
        let path = withUID
            ? "/v1.0/users/\(uid)/devices/\(deviceID)/stream/actions/allocate"
            : "/v1.0/devices/\(deviceID)/stream/actions/allocate"
        return await request(method: "POST", path: path, body: ["type": type])
    }
    // MARK: - 第六版新增接口（智能生活功能对齐，均为官方云 API）

    /// 日志记录（含关门 close_record）。官方文档为 action 形式 doorLock.operateRecords，
    /// REST 路径未公开，这里按命名惯例试两个候选路径，成败都如实显示在诊断探针里。
    func operateRecords(path: String) async -> APIResult {
        await request(method: "GET", path: path,
                      query: ["start_time": "0", "end_time": "0",
                              "log_categories": "unlock_record,close_record,alarm_record,operation",
                              "page_size": "50"])
    }

    /// 开门/告警合并记录（文档标注 Wi-Fi 门禁，门锁是否给数据实测为准）。
    func doorLockRecords() async -> APIResult {
        await request(method: "GET",
                      path: "/v1.0/devices/\(deviceID)/door-lock/records",
                      query: ["target_standard_dp_codes":
                              "unlock_fingerprint,unlock_password,unlock_temporary,unlock_card,unlock_face,unlock_app,lock_record,lock_local_record,closed_opened,alarm_lock,doorbell",
                              "start_time": "0", "end_time": "0",
                              "page_no": "1", "page_size": "50"])
    }

    /// 临时密码列表 GET /v1.0/devices/{id}/door-lock/temp-passwords
    func tempPasswords() async -> APIResult {
        await request(method: "GET",
                      path: "/v1.0/devices/\(deviceID)/door-lock/temp-passwords")
    }

    /// 创建临时密码。加密按官方文档：ticket_key 先用 Access Secret 做
    /// AES-256-ECB 解密得原始密钥，再用它 AES-128-ECB/PKCS7 加密 7 位密码，输出 hex。
    func createTempPassword(name: String, password: String,
                            effective: Int, invalid: Int,
                            schedule: [[String: Any]]?) async -> APIResult {
        let ticket = await passwordTicket()
        guard ticket.success, let r = ticket.result as? [String: Any],
              let ticketID = r["ticket_id"] as? String,
              let ticketKeyHex = r["ticket_key"] as? String else {
            return APIResult(success: false, code: ticket.code,
                             msg: "取票据失败：\(ticket.summaryLine)",
                             result: nil, raw: ticket.raw, httpStatus: ticket.httpStatus)
        }
        guard let rawKey = Self.decryptTicketKey(ticketKeyHex, secret: accessSecret),
              let cipherHex = Self.encryptPassword(password, key: rawKey) else {
            return APIResult(success: false, code: nil,
                             msg: "密码加密失败（ticket_key 解密异常，密钥长度 \(ticketKeyHex.count)）",
                             result: nil, raw: [:], httpStatus: 0)
        }
        var body: [String: Any] = ["name": name, "password": cipherHex,
                                   "password_type": "ticket", "ticket_id": ticketID,
                                   "effective_time": effective, "invalid_time": invalid,
                                   "type": 0]
        if let schedule, !schedule.isEmpty {
            body["schedule_list"] = schedule
            body["time_zone"] = "Asia/Shanghai"
        }
        return await request(method: "POST",
                             path: "/v1.0/devices/\(deviceID)/door-lock/temp-password",
                             body: body)
    }

    func deleteTempPassword(id: String) async -> APIResult {
        await request(method: "DELETE",
                      path: "/v1.0/devices/\(deviceID)/door-lock/temp-passwords/\(id)")
    }

    /// 门锁成员（家庭用户+解锁方式）GET /v1.0/smart-lock/devices/{id}/users
    func lockUsers(codes: String = "unlock_fingerprint,unlock_password,unlock_card,unlock_face,unlock_hand,unlock_finger_vein") async -> APIResult {
        await request(method: "GET",
                      path: "/v1.0/smart-lock/devices/\(deviceID)/users",
                      query: ["codes": codes])
    }

    /// 设备指令集（可下发 DP）GET /v1.0/iot-03/devices/{id}/functions
    func deviceFunctions() async -> APIResult {
        await request(method: "GET", path: "/v1.0/iot-03/devices/\(deviceID)/functions")
    }

    /// 下发 DP 指令 POST /v1.0/iot-03/devices/{id}/commands
    func sendCommand(code: String, value: Any) async -> APIResult {
        await request(method: "POST",
                      path: "/v1.0/iot-03/devices/\(deviceID)/commands",
                      body: ["commands": [["code": code, "value": value]]])
    }

    /// 远程开锁开关 POST /v1.0/devices/{id}/door-lock/remote-unlock/config
    func remoteUnlockConfig(type: String, open: Bool) async -> APIResult {
        await request(method: "POST",
                      path: "/v1.0/devices/\(deviceID)/door-lock/remote-unlock/config",
                      body: ["remote_unlock_type": type, "open": open])
    }

    /// 用户家庭列表 GET /v1.0/users/{uid}/homes
    func userHomes() async -> APIResult {
        let u = await ensureUID()
        guard !u.isEmpty else {
            return APIResult(success: false, code: nil, msg: "uid 为空，查不了家庭",
                             result: nil, raw: [:], httpStatus: 0)
        }
        return await request(method: "GET", path: "/v1.0/users/\(u)/homes")
    }

    /// 家庭成员 GET /v1.0/homes/{home_id}/members
    func homeMembers(homeID: String) async -> APIResult {
        await request(method: "GET", path: "/v1.0/homes/\(homeID)/members")
    }

    /// 场景列表 GET /v1.1/homes/{home_id}/scenes
    func scenes(homeID: String) async -> APIResult {
        await request(method: "GET", path: "/v1.1/homes/\(homeID)/scenes")
    }

    /// 触发场景 POST /v1.0/homes/{home_id}/scenes/{scene_id}/trigger
    func triggerScene(homeID: String, sceneID: String) async -> APIResult {
        await request(method: "POST",
                      path: "/v1.0/homes/\(homeID)/scenes/\(sceneID)/trigger")
    }

    // MARK: - AES-ECB（临时密码/相册封面解密共用）

    static func aesECB(data: Data, key: Data, encrypt: Bool, pkcs7: Bool) -> Data? {
        let keyLen = key.count
        guard [16, 24, 32].contains(keyLen) else { return nil }
        var out = Data(count: data.count + kCCBlockSizeAES128)
        var outLen = 0
        let status = data.withUnsafeBytes { inPtr in
            key.withUnsafeBytes { keyPtr in
                out.withUnsafeMutableBytes { outPtr in
                    CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionECBMode | (pkcs7 ? kCCOptionPKCS7Padding : 0)),
                            keyPtr.baseAddress, keyLen, nil,
                            inPtr.baseAddress, data.count,
                            outPtr.baseAddress, data.count + kCCBlockSizeAES128, &outLen)
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return out.prefix(outLen)
    }

    static func hexData(_ hex: String) -> Data? {
        let clean = hex.trimmingCharacters(in: .whitespaces)
        guard clean.count % 2 == 0 else { return nil }
        var data = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        return data
    }

    /// ticket_key(hex) --AES-256-ECB(Access Secret)--> 原始密钥。
    /// 解密结果可能带 PKCS7 填充或为 hex 文本，逐一兼容，最终取 16 字节密钥。
    static func decryptTicketKey(_ ticketKeyHex: String, secret: String) -> Data? {
        guard let cipher = hexData(ticketKeyHex) else { return nil }
        let secretData = Data(secret.utf8)
        for pkcs7 in [true, false] {
            guard let plain = aesECB(data: cipher, key: secretData,
                                     encrypt: false, pkcs7: pkcs7) else { continue }
            if plain.count == 16 { return plain }
            if let text = String(data: plain, encoding: .utf8)?
                .trimmingCharacters(in: CharacterSet(charactersIn: "\0 ")),
               let key = hexData(text), key.count == 16 { return key }
            if plain.count > 16 { return plain.prefix(16) }
        }
        return nil
    }

    static func encryptPassword(_ password: String, key: Data) -> String? {
        guard let cipher = aesECB(data: Data(password.utf8), key: key,
                                  encrypt: true, pkcs7: true) else { return nil }
        return cipher.map { String(format: "%02X", $0) }.joined()
    }


    /// 相册封面解密（官方门锁图像文档）：AES/CBC/PKCS5Padding，
    /// 文件布局 4 字节占位 + 16 字节 IV + 44 字节占位 + 密文，密钥为 fileKey 原文。
    /// 第六版误用 ECB 全文件解密必失败；这里官方格式优先，再兼容 ECB/明文。
    static func decryptAlbumCover(data: Data, fileKey: String) -> Data? {
        let key = Data(fileKey.utf8)
        guard [16, 24, 32].contains(key.count) else { return nil }
        if data.count > 64 {
            let iv = data.subdata(in: 4..<20)
            let cipher = data.subdata(in: 64..<data.count)
            if let plain = aesCBC(data: cipher, key: key, iv: iv) { return plain }
        }
        if let plain = aesCBC(data: data, key: key, iv: Data(count: 16)) { return plain }
        if let plain = aesECB(data: data, key: key, encrypt: false, pkcs7: true) { return plain }
        if let plain = aesECB(data: data, key: key, encrypt: false, pkcs7: false) { return plain }
        if let hexKey = hexData(fileKey), hexKey.count == 16,
           let plain = aesECB(data: data, key: hexKey, encrypt: false, pkcs7: false) {
            return plain
        }
        return nil
    }

    /// 第二十四版：事件视频多变体解密探针。官方文档（门锁图像和视频）：
    /// 影像 AES/CBC/PKCS5Padding，布局 4 占位+16 IV+44 占位+密文，
    /// 密钥为字符串原文 getBytes()。第二十三版按此解 mediaKey 未命中，
    /// 说明本锁 mediaKey 处理不同，逐变体试：密钥原文/hex/Base64/MD5/
    /// 首尾16/封面 fileKey × CBC布局/CBC头IV/CBC零IV/ECB，含无填充。
    static func mediaPlainCandidates(data: Data, mediaKey: String,
                                     fileKey: String,
                                     extraKeys: [(name: String, value: String)] = [])
        -> [(name: String, plain: Data)] {
        var keys: [(String, Data)] = []
        func addKey(_ name: String, _ key: Data?) {
            guard let key, [16, 24, 32].contains(key.count),
                  !keys.contains(where: { $0.1 == key }) else { return }
            keys.append((name, key))
        }
        let mk = mediaKey.trimmingCharacters(in: .whitespaces)
        addKey("mediaKey原文", Data(mk.utf8))
        if mk.count > 16 {
            addKey("mediaKey首16", Data(mk.prefix(16).utf8))
            addKey("mediaKey尾16", Data(mk.suffix(16).utf8))
        }
        addKey("mediaKey-hex", hexData(mk))
        addKey("mediaKey-base64", Data(base64Encoded: mk))
        addKey("mediaKey-MD5", Data(Insecure.MD5.hash(data: Data(mk.utf8))))
        addKey("mediaKey-MD5hex首16",
               Data(Insecure.MD5.hash(data: Data(mk.utf8))
                   .map { String(format: "%02x", $0) }.joined().prefix(16).utf8))
        addKey("fileKey原文", Data(fileKey.utf8))
        addKey("fileKey-hex", hexData(fileKey))
        // 第二十八版：未用密钥字段/localKey 候选（原文/hex/base64/MD5）
        for e in extraKeys {
            let v = e.value.trimmingCharacters(in: .whitespaces)
            addKey("\(e.name)原文", Data(v.utf8))
            if v.count > 16 {
                addKey("\(e.name)首16", Data(v.prefix(16).utf8))
                addKey("\(e.name)尾16", Data(v.suffix(16).utf8))
            }
            addKey("\(e.name)-hex", hexData(v))
            addKey("\(e.name)-base64", Data(base64Encoded: v))
            addKey("\(e.name)-MD5", Data(Insecure.MD5.hash(data: Data(v.utf8))))
        }

        var out: [(String, Data)] = [("未解密直读", data)]
        let trimmed = data.prefix(data.count / 16 * 16)
        for (kname, key) in keys {
            var variants: [(String, Data?)] = []
            if data.count > 64 {
                let iv = data.subdata(in: 4..<20)
                let cipher = data.subdata(in: 64..<data.count)
                let cipherTrim = cipher.prefix(cipher.count / 16 * 16)
                variants.append(("CBC官方布局", aesCBC(data: cipher, key: key, iv: iv)))
                variants.append(("CBC官方布局无填充",
                                 aesCBC(data: Data(cipherTrim), key: key, iv: iv, pkcs7: false)))
            }
            if data.count > 16 {
                let iv = data.subdata(in: 0..<16)
                let cipher = data.subdata(in: 16..<data.count)
                let cipherTrim = cipher.prefix(cipher.count / 16 * 16)
                variants.append(("CBC头IV", aesCBC(data: cipher, key: key, iv: iv)))
                variants.append(("CBC头IV无填充",
                                 aesCBC(data: Data(cipherTrim), key: key, iv: iv, pkcs7: false)))
            }
            variants.append(("CBC零IV", aesCBC(data: Data(trimmed), key: key,
                                              iv: Data(count: 16))))
            variants.append(("CBC零IV无填充", aesCBC(data: Data(trimmed), key: key,
                                                    iv: Data(count: 16), pkcs7: false)))
            variants.append(("ECB", aesECB(data: Data(trimmed), key: key,
                                           encrypt: false, pkcs7: true)))
            variants.append(("ECB无填充", aesECB(data: Data(trimmed), key: key,
                                               encrypt: false, pkcs7: false)))
            for (vname, plain) in variants {
                if let plain, plain.count > 1024 {
                    out.append(("\(kname)·\(vname)", plain))
                }
            }
        }
        return out
    }

    // MARK: 第二十七版 事件视频严格验证
    // 第二十六版假命中：随机 SOI/EOI 计数把 OFB 解出的噪声当 MJPEG
    // （首帧长 92 字节）。本版命中标准收紧：JPEG 帧必须 >2KB、UIImage
    // 真能解码、尺寸近 864×480（或旋转后 480×864）、至少 3 帧连续可解；
    // 另加 H.264 路线：Annex B 起始码 + SPS/PPS/IDR 且 SPS 能建格式描述、
    // 尺寸合理。探针阶段（前 64KB）先过单帧/SPS 严格关，整段解完再验
    // 多帧，验不过继续试下一组合。全不命中诊断只留结论 + 头64。

    /// 严格 JPEG 帧切分：只收 >2KB、真解码、尺寸合理的帧。
    /// 返回连续合格帧（遇到不合格帧即停，计连续段）。
    static func strictJPEGFrames(_ d: Data, limit: Int = 600) -> [UIImage] {
        let bytes = [UInt8](d)
        var frames: [UIImage] = []
        var i = 0
        while i + 3 < bytes.count, frames.count < limit {
            guard bytes[i] == 0xFF, bytes[i + 1] == 0xD8 else { i += 1; continue }
            var j = i + 2
            while j + 1 < bytes.count, !(bytes[j] == 0xFF && bytes[j + 1] == 0xD9) { j += 1 }
            guard j + 1 < bytes.count else { break }
            let frameLen = j + 2 - i
            if frameLen > 2048,
               let img = UIImage(data: Data(bytes[i...(j + 1)])),
               let cg = img.cgImage, Self.reasonableSize(cg.width, cg.height) {
                frames.append(img)
            } else if !frames.isEmpty {
                break // 已有连续合格帧后出现不合格帧，连续段结束
            }
            i = j + 2
        }
        return frames
    }

    static func reasonableSize(_ w: Int, _ h: Int) -> Bool {
        guard w >= 320, w <= 1920, h >= 240, h <= 1920 else { return false }
        let r = Double(w) / Double(h)
        return (r >= 1.2 && r <= 2.4) || (r >= 0.42 && r <= 0.84)
    }

    /// H.264 Annex B 严格识别：起始码分 NAL，须有 SPS(7)/PPS(8)/IDR(5)，
    /// SPS/PPS 能建 CMVideoFormatDescription 且尺寸合理。
    static func h264Info(_ d: Data) -> (sps: Data, pps: Data, idrCount: Int,
                                         width: Int, height: Int)? {
        let nals = TSDemuxer.splitNALs(d)
        var sps: Data? = nil, pps: Data? = nil, idr = 0, slices = 0
        for nal in nals {
            guard let first = nal.first, first & 0x80 == 0 else { continue }
            switch first & 0x1F {
            case 7: if nal.count >= 4, nal.count <= 128 { sps = sps ?? nal }
            case 8: if nal.count >= 2, nal.count <= 64 { pps = pps ?? nal }
            case 5: idr += 1; slices += 1
            case 1: slices += 1
            default: break
            }
        }
        guard let sps, let pps, idr >= 1, slices >= 3 else { return nil }
        var desc: CMVideoFormatDescription? = nil
        let status: OSStatus = sps.withUnsafeBytes { spsRaw in
            pps.withUnsafeBytes { ppsRaw in
                let pointers: [UnsafePointer<UInt8>] = [
                    spsRaw.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    ppsRaw.baseAddress!.assumingMemoryBound(to: UInt8.self)]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2,
                    parameterSetPointers: pointers,
                    parameterSetSizes: [sps.count, pps.count],
                    nalUnitHeaderLength: 4, formatDescriptionOut: &desc)
            }
        }
        guard status == noErr, let desc else { return nil }
        let dim = CMVideoFormatDescriptionGetDimensions(desc)
        guard reasonableSize(Int(dim.width), Int(dim.height)) else { return nil }
        return (sps, pps, idr, Int(dim.width), Int(dim.height))
    }

    /// 第三十一版：AVCC 长度前缀 NAL 解析（u32be/u32le 长度 + NAL）。
    /// 严格：每段长度落在剩余内、NAL forbidden_zero_bit=0、类型 1...12，
    /// 至少 2 段且覆盖过半才转 Annex B；随机数据几乎不可能连过两段。
    static func avccToAnnexB(_ d: Data, bigEndian: Bool) -> Data? {
        let b = [UInt8](d)
        guard b.count > 16 else { return nil }
        var out = Data()
        var pos = 0, count = 0
        while pos + 5 <= b.count {
            let len = bigEndian
                ? Int(UInt32(b[pos]) << 24 | UInt32(b[pos + 1]) << 16
                      | UInt32(b[pos + 2]) << 8 | UInt32(b[pos + 3]))
                : Int(UInt32(b[pos]) | UInt32(b[pos + 1]) << 8
                      | UInt32(b[pos + 2]) << 16 | UInt32(b[pos + 3]) << 24)
            guard len >= 1, pos + 4 + len <= b.count else { break }
            let head = b[pos + 4]
            guard head & 0x80 == 0, (1...12).contains(Int(head & 0x1F))
            else { break }
            out.append(contentsOf: [0, 0, 0, 1])
            out.append(contentsOf: b[(pos + 4)..<(pos + 4 + len)])
            pos += 4 + len
            count += 1
            if count >= 4000 { break }
        }
        guard count >= 2, pos > b.count / 2 else { return nil }
        return out
    }

    /// AVCC 头部探针：首段长度合理、NAL 类型为 SPS/PPS/IDR/SEI/AUD/slice，
    /// 且第二段紧随其后同样合法（探针只解了前 8KB，首段可能超长，
    /// 此时只验首段头 + 长度不超过整帧量级）。
    static func avccHeadLooksMedia(_ d: Data) -> Bool {
        let b = [UInt8](d.prefix(8192))
        guard b.count > 9 else { return false }
        for bigEndian in [true, false] {
            func lenAt(_ p: Int) -> Int {
                bigEndian
                    ? Int(UInt32(b[p]) << 24 | UInt32(b[p + 1]) << 16
                          | UInt32(b[p + 2]) << 8 | UInt32(b[p + 3]))
                    : Int(UInt32(b[p]) | UInt32(b[p + 1]) << 8
                          | UInt32(b[p + 2]) << 16 | UInt32(b[p + 3]) << 24)
            }
            let len = lenAt(0)
            let head = b[4]
            guard len >= 2, len <= 2_000_000, head & 0x80 == 0,
                  [1, 5, 6, 7, 8, 9].contains(Int(head & 0x1F)) else { continue }
            if 4 + len + 5 <= b.count {
                let len2 = lenAt(4 + len)
                let head2 = b[4 + len + 4]
                if len2 >= 1, len2 <= 2_000_000, head2 & 0x80 == 0,
                   (1...12).contains(Int(head2 & 0x1F)) { return true }
            } else if head & 0x1F == 7 || head & 0x1F == 5 {
                return true // 首段超探针长且为 SPS/IDR
            }
        }
        return false
    }

    /// 整段严格命中判定（JPEG 多帧连续 / H.264 Annex B / AVCC / ftyp）。
    static func strictMediaVerdict(_ d: Data) -> String? {
        if d.count > 12, d.subdata(in: 4..<8) == Data("ftyp".utf8) { return "MP4(ftyp)" }
        let frames = strictJPEGFrames(d, limit: 8)
        if frames.count >= 3, let cg = frames[0].cgImage {
            return "MJPEG \(frames.count)+帧 \(cg.width)×\(cg.height)"
        }
        if let h = h264Info(d) {
            return "H.264 \(h.width)×\(h.height) IDR\(h.idrCount)"
        }
        for bigEndian in [true, false] {
            if let annexB = avccToAnnexB(d, bigEndian: bigEndian),
               let h = h264Info(annexB) {
                return "H.264-AVCC\(bigEndian ? "be" : "le") \(h.width)×\(h.height) IDR\(h.idrCount)"
            }
        }
        return nil
    }

    static func mediaContainerParse(data: Data, mediaKey: String, fileKey: String,
                                    extraKeys: [(name: String, value: String)] = [])
        -> (plain: Data?, how: String, diag: String) {
        let bytes = [UInt8](data)
        func hex(_ slice: ArraySlice<UInt8>) -> String {
            slice.map { String(format: "%02x", $0) }.joined(separator: " ")
        }
        var diag = "容器探针：长 \(data.count) mod16=\(data.count % 16)"
        diag += "\n头64 \(hex(bytes.prefix(64)))"
        // 头字段小端显示：首字节 01，其后 u32 LE
        // [0,2,20,864,480,0,105,16,0,8000]（帧率20/宽864/高480/帧数105/采样8000）
        if bytes.count > 41, bytes[0] == 1 {
            let fields = (0..<10).map { k -> UInt32 in
                let o = 1 + k * 4
                return UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8
                    | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
            }
            diag += "\n容器头41字段(小端) \(fields.map(String.init).joined(separator: ","))"
        }
        // 探针关（前 64KB）：单帧严格 JPEG 或 H.264 SPS/PPS/IDR 或 ftyp，
        // 随机 SOI 不算。整段解完再过 strictMediaVerdict 多帧关。
        func probePass(_ d: Data) -> Bool {
            if d.count > 12, d.subdata(in: 4..<8) == Data("ftyp".utf8) { return true }
            if !strictJPEGFrames(d, limit: 1).isEmpty { return true }
            return h264Info(d) != nil
        }
        var keyList: [(String, Data)] = [
            ("mediaKey", Data(mediaKey.utf8)), ("fileKey", Data(fileKey.utf8)),
            ("mediaKey-MD5", Data(Insecure.MD5.hash(data: Data(mediaKey.utf8))))]
        // 第二十八版：额外密钥候选进容器探针（原文+MD5，去重）
        for e in extraKeys {
            let v = e.value.trimmingCharacters(in: .whitespaces)
            for (n, k) in [(e.name, Data(v.utf8)),
                           ("\(e.name)-MD5", Data(Insecure.MD5.hash(data: Data(v.utf8))))]
            where [16, 24, 32].contains(k.count)
                && !keyList.contains(where: { $0.1 == k }) {
                keyList.append((n, k))
            }
        }
        let ivList: [(String, Data)] = [
            ("零IV", Data(count: 16)),
            ("IV=mediaKey", Data(mediaKey.utf8).prefix(16)),
            ("IV=fileKey", Data(fileKey.utf8).prefix(16)),
            ("IV@1", data.count > 17 ? data.subdata(in: 1..<17) : Data(count: 16)),
            ("IV@25", data.count > 41 ? data.subdata(in: 25..<41) : Data(count: 16)),
            ("IV@4", data.count > 20 ? data.subdata(in: 4..<20) : Data(count: 16))]
        let streamModes: [(String, CCMode)] = [("CTR", CCMode(kCCModeCTR)),
            ("CFB", CCMode(kCCModeCFB)), ("OFB", CCMode(kCCModeOFB)),
            ("CFB8", CCMode(kCCModeCFB8))]
        for start in [41, 40, 42, 44, 48, 56, 64, 20, 0] where bytes.count > start + 4096 {
            let cipherAll = data.subdata(in: start..<bytes.count)
            let probe = cipherAll.prefix(min(cipherAll.count, 65536))
            for (kname, key) in keyList where [16, 24, 32].contains(key.count) {
                // XOR 重复密钥
                let kb = [UInt8](key)
                var xored = [UInt8](probe)
                for i in xored.indices { xored[i] ^= kb[i % kb.count] }
                if probePass(Data(xored)) {
                    var full = [UInt8](cipherAll)
                    for i in full.indices { full[i] ^= kb[i % kb.count] }
                    if let verdict = strictMediaVerdict(Data(full)) {
                        diag += "\n严格命中 帧头\(start)·\(kname)·XOR \(verdict)"
                        return (Data(full), "帧头\(start)·\(kname)·XOR", diag)
                    }
                }
                for (ivName, iv) in ivList where iv.count == 16 {
                    for (mname, mode) in streamModes {
                        guard let pp = aesStream(data: Data(probe), key: key, iv: iv, mode: mode),
                              probePass(pp),
                              let plain = aesStream(data: cipherAll, key: key, iv: iv, mode: mode),
                              let verdict = strictMediaVerdict(plain)
                        else { continue }
                        diag += "\n严格命中 帧头\(start)·\(kname)·\(mname)·\(ivName) \(verdict)"
                        return (plain, "帧头\(start)·\(kname)·\(mname)·\(ivName)", diag)
                    }
                    let probeTrim = Data(probe.prefix(probe.count / 16 * 16))
                    let allTrim = Data(cipherAll.prefix(cipherAll.count / 16 * 16))
                    for (mname, pp, full) in [
                        ("CBC", aesCBC(data: probeTrim, key: key, iv: iv, pkcs7: false),
                         aesCBC(data: allTrim, key: key, iv: iv, pkcs7: false)),
                        ("ECB", aesECB(data: probeTrim, key: key, encrypt: false, pkcs7: false),
                         aesECB(data: allTrim, key: key, encrypt: false, pkcs7: false))] {
                        guard let pp, probePass(pp), let plain = full,
                              let verdict = strictMediaVerdict(plain) else { continue }
                        diag += "\n严格命中 帧头\(start)·\(kname)·\(mname)·\(ivName) \(verdict)"
                        return (plain, "帧头\(start)·\(kname)·\(mname)·\(ivName)", diag)
                    }
                }
            }
        }
        diag += "\n结论：全部组合严格验证未命中（随机SOI不算），暂播不了"
        return (nil, "", diag)
    }

    // MARK: 第二十九版 帧链深挖（逐帧头/逐帧 IV/密钥派生）
    // 全网无公开实现（官方只给 ipc-player / RecordVideo 组件，encryptKey
    // =mediaKey 已证实）。本版：①按头字段（105 帧）找长度链自洽的帧
    // 结构（起点×帧头长×长度字段位置/端序×含头与否×对齐）；②逐帧解密
    // IV 候选（零/key/序号 LE·BE/帧头首尾16/MD5(key+序号)/帧内 IV/
    // 官方 64 布局）× CBC/ECB/CTR/CFB/OFB/XOR；③密钥派生
    // mediaKey±file_id/upload_time/device_id 的 MD5/SHA 前 16。
    // 命中仍走严格验证（真解码多帧/H.264），随机标记不算。

    static func mediaFrameChainParse(data: Data, mediaKey: String, fileKey: String,
                                     seeds: [(name: String, value: String)] = [],
                                     extraKeys: [(name: String, value: String)] = [])
        -> (plain: Data?, how: String, diag: String) {
        let bytes = [UInt8](data)
        func u32le(_ o: Int) -> Int {
            guard o >= 0, o + 4 <= bytes.count else { return -1 }
            return Int(UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8
                       | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24)
        }
        func u32be(_ o: Int) -> Int {
            guard o >= 0, o + 4 <= bytes.count else { return -1 }
            return Int(UInt32(bytes[o]) << 24 | UInt32(bytes[o + 1]) << 16
                       | UInt32(bytes[o + 2]) << 8 | UInt32(bytes[o + 3]))
        }
        func u16le(_ o: Int) -> Int {
            guard o >= 0, o + 2 <= bytes.count else { return -1 }
            return Int(bytes[o]) | Int(bytes[o + 1]) << 8
        }
        func u16be(_ o: Int) -> Int {
            guard o >= 0, o + 2 <= bytes.count else { return -1 }
            return Int(bytes[o]) << 8 | Int(bytes[o + 1])
        }
        var keys: [(String, Data)] = []
        func addKey(_ name: String, _ key: Data?) {
            guard let key, [16, 24, 32].contains(key.count),
                  !keys.contains(where: { $0.1 == key }) else { return }
            keys.append((name, key))
        }
        addKey("mediaKey", Data(mediaKey.utf8))
        addKey("fileKey", Data(fileKey.utf8))
        addKey("mediaKey-MD5", Data(Insecure.MD5.hash(data: Data(mediaKey.utf8))))
        addKey("fileKey-MD5", Data(Insecure.MD5.hash(data: Data(fileKey.utf8))))
        // 第三十版：密钥变体（AES-256 拼接/逆序/大小写/MD5hex32/SHA256）
        addKey("mediaKey×2", Data((mediaKey + mediaKey).utf8))
        addKey("fileKey×2", Data((fileKey + fileKey).utf8))
        addKey("mediaKey逆序", Data(String(mediaKey.reversed()).utf8))
        addKey("mediaKey大写", Data(mediaKey.uppercased().utf8))
        addKey("mediaKey小写", Data(mediaKey.lowercased().utf8))
        addKey("mediaKey-MD5hex32", Data(Insecure.MD5.hash(data: Data(mediaKey.utf8))
            .map { String(format: "%02x", $0) }.joined().utf8))
        addKey("mediaKey-SHA256", Data(SHA256.hash(data: Data(mediaKey.utf8))))
        // 第三十一版：localKey 等额外密钥此前只进了整文件探针，帧链没试过
        for e in extraKeys {
            let v = e.value.trimmingCharacters(in: .whitespaces)
            addKey(e.name, Data(v.utf8))
            addKey("\(e.name)-MD5", Data(Insecure.MD5.hash(data: Data(v.utf8))))
            addKey("\(e.name)-hex", hexData(v))
            addKey("\(e.name)-base64", Data(base64Encoded: v))
        }
        for seed in seeds where !seed.value.isEmpty {
            for (label, s) in [("mk+种子", mediaKey + seed.value),
                               ("种子+mk", seed.value + mediaKey),
                               ("mk:种子", mediaKey + ":" + seed.value)] {
                addKey("派生·\(seed.name)·MD5(\(label))",
                       Data(Insecure.MD5.hash(data: Data(s.utf8))))
                addKey("派生·\(seed.name)·SHA(\(label))",
                       Data(SHA256.hash(data: Data(s.utf8)).prefix(16)))
            }
        }
        var diag = "帧链探针：密钥候选 \(keys.count)（含派生）"
        func headLooksMedia(_ d: Data) -> Bool {
            // 第三十一版：明文可能是 AVCC 长度前缀，此前头部检查会漏掉
            if avccHeadLooksMedia(d) { return true }
            let b = [UInt8](d.prefix(160))
            if b.count > 8, Array(b[4..<8]) == [UInt8]("ftyp".utf8) { return true }
            for i in b.indices.dropLast() {
                if b[i] == 0xFF, b[i + 1] == 0xD8 { return true }
                if i + 4 < b.count, b[i] == 0, b[i + 1] == 0, b[i + 2] == 0,
                   b[i + 3] == 1, b[i + 4] & 0x1F == 7 { return true }
                if i + 3 < b.count, b[i] == 0, b[i + 1] == 0, b[i + 2] == 1,
                   b[i + 3] & 0x1F == 7 { return true }
            }
            return false
        }
        // 派生密钥整流（41 起）先试
        if bytes.count > 41 + 4096 {
            let cipherAll = data.subdata(in: 41..<bytes.count)
            let probe = Data(cipherAll.prefix(65536))
            let probeTrim = Data(probe.prefix(probe.count / 16 * 16))
            let allTrim = Data(cipherAll.prefix(cipherAll.count / 16 * 16))
            for (kname, key) in keys where kname.hasPrefix("派生") {
                for (ivName, iv) in [("零IV", Data(count: 16)),
                                     ("IV=key", Data(key.prefix(16)))] {
                    let trials: [(String, Data?, Data?)] = [
                        ("CTR", aesStream(data: probe, key: key, iv: iv, mode: CCMode(kCCModeCTR)),
                         aesStream(data: cipherAll, key: key, iv: iv, mode: CCMode(kCCModeCTR))),
                        ("CFB", aesStream(data: probe, key: key, iv: iv, mode: CCMode(kCCModeCFB)),
                         aesStream(data: cipherAll, key: key, iv: iv, mode: CCMode(kCCModeCFB))),
                        ("OFB", aesStream(data: probe, key: key, iv: iv, mode: CCMode(kCCModeOFB)),
                         aesStream(data: cipherAll, key: key, iv: iv, mode: CCMode(kCCModeOFB))),
                        ("CBC", aesCBC(data: probeTrim, key: key, iv: iv, pkcs7: false),
                         aesCBC(data: allTrim, key: key, iv: iv, pkcs7: false)),
                        ("ECB", aesECB(data: probeTrim, key: key, encrypt: false, pkcs7: false),
                         aesECB(data: allTrim, key: key, encrypt: false, pkcs7: false))]
                    for (mname, pp, full) in trials {
                        guard let pp, headLooksMedia(pp),
                              strictMediaVerdict(pp) != nil,
                              let plain = full,
                              let verdict = strictMediaVerdict(plain) else { continue }
                        let how = "派生整流·\(kname)·\(mname)·\(ivName)"
                        diag += "\n严格命中 \(how) \(verdict)"
                        return (plain, how, diag)
                    }
                }
            }
        }
        // 长度链自洽帧结构搜索
        struct Chain {
            var start: Int; var headerLen: Int; var lenName: String
            var includesHeader: Bool; var align: Int
            var frames: [(head: Int, payload: Int, len: Int)]
            var end: Int; var score: Int
        }
        func readLen(_ kind: Int, _ o: Int) -> Int {
            switch kind {
            case 0: return u32le(o)
            case 1: return u32be(o)
            case 2: return u16le(o)
            default: return u16be(o)
            }
        }
        var chains: [Chain] = []
        for start in [41, 40, 44, 48, 56, 64, 0] where bytes.count > start + 4096 {
            for headerLen in [4, 8, 12, 16, 20, 24, 28, 32, 40, 48, 56, 64] {
                var specs: [(String, Int, Int)] = []
                var off = 0
                while off + 4 <= headerLen {
                    specs.append(("u32le@\(off)", off, 0))
                    specs.append(("u32be@\(off)", off, 1))
                    off += 4
                }
                specs.append(("u16le@0", 0, 2))
                specs.append(("u16be@0", 0, 3))
                if headerLen >= 4 { specs.append(("u16le@2", 2, 2)) }
                for (lenName, lenOff, kind) in specs {
                    for includes in [false, true] {
                        for align in [1, 16, 4] {
                            var pos = start
                            var frames: [(head: Int, payload: Int, len: Int)] = []
                            while pos + headerLen <= bytes.count, frames.count < 2000 {
                                let raw = readLen(kind, pos + lenOff)
                                let plen = includes ? raw - headerLen : raw
                                guard plen >= 16, plen <= 2_000_000,
                                      pos + headerLen + plen <= bytes.count else { break }
                                frames.append((pos, pos + headerLen, plen))
                                var step = headerLen + plen
                                if align > 1 { step = ((step + align - 1) / align) * align }
                                pos += step
                            }
                            guard frames.count >= 10 else { continue }
                            let remain = bytes.count - pos
                            let endClose = remain >= 0 && remain <= 64
                            let countMatch = abs(frames.count - 105) <= 20
                            guard endClose || countMatch else { continue }
                            let score = (endClose ? 1000 : 0) + (countMatch ? 500 : 0)
                                + frames.count - abs(remain) / 1024
                            chains.append(Chain(start: start, headerLen: headerLen,
                                                lenName: lenName, includesHeader: includes,
                                                align: align, frames: frames,
                                                end: pos, score: score))
                        }
                    }
                }
            }
        }
        chains.sort { $0.score > $1.score }
        // 第三十版：实测帧结构 40起/24字节帧头/长度u32le@20，176帧尾余16。
        // 全解析前 3 帧帧头（hex + u32le 字段），看时间戳/序号/IV 位置。
        if bytes.count > 64 {
            var pos = 40
            for fi in 0..<3 where pos + 24 <= bytes.count {
                let headBytes = Array(bytes[pos..<(pos + 24)])
                let hex = headBytes.map { String(format: "%02x", $0) }
                    .joined(separator: " ")
                let fields = (0..<6).map { u32le(pos + $0 * 4) }
                diag += "\n帧头\(fi) @\(pos) \(hex)"
                diag += "\n帧头\(fi)字段u32le \(fields.map(String.init).joined(separator: ","))"
                let plen = u32le(pos + 20)
                guard plen >= 16, plen <= 2_000_000,
                      pos + 24 + plen <= bytes.count else { break }
                pos += 24 + plen
            }
        }
        // 第三十一版：帧头结构定版为 16 字节 IV + 类型 + 长度 + 载荷。
        // 首帧以 IV=帧头前16 解密，输出各模式首选组合明文头32 hex 判读。
        if bytes.count > 64 + 32 {
            let iv = data.subdata(in: 40..<56)
            let payload = data.subdata(in: 64..<min(bytes.count, 64 + 8192))
            let payloadTrim = Data(payload.prefix(payload.count / 16 * 16))
            func hex32(_ d: Data?) -> String {
                guard let d else { return "解不出" }
                return [UInt8](d.prefix(32))
                    .map { String(format: "%02x", $0) }.joined(separator: " ")
            }
            diag += "\n首帧载荷头32(未解密) \(hex32(payload))"
            let headKeys = keys.filter {
                $0.0 == "mediaKey" || $0.0 == "fileKey"
                    || $0.0.contains("localKey") && !$0.0.contains("-")
            }
            for (kname, key) in headKeys {
                diag += "\n首帧头32 \(kname)·CBC·IV=帧头前16 "
                    + hex32(aesCBC(data: payloadTrim, key: key, iv: iv, pkcs7: false))
                for (mname, mode) in [("CTR", CCMode(kCCModeCTR)),
                                       ("CFB", CCMode(kCCModeCFB)),
                                       ("OFB", CCMode(kCCModeOFB))] {
                    diag += "\n首帧头32 \(kname)·\(mname)·IV=帧头前16 "
                        + hex32(aesStream(data: payload, key: key, iv: iv, mode: mode))
                }
            }
        }
        diag += "\n自洽帧链 \(chains.count) 条"
        for c in chains.prefix(3) {
            diag += "\n链 起\(c.start) 头\(c.headerLen) \(c.lenName)"
                + "\(c.includesHeader ? "含头" : "") 对齐\(c.align)"
                + " 帧\(c.frames.count) 尾余\(bytes.count - c.end)"
                + " 首帧长\(c.frames.first?.len ?? 0)"
        }
        func makeIV(_ kind: String, idx: Int, head: Int, headerLen: Int, key: Data) -> Data {
            var iv = [UInt8](repeating: 0, count: 16)
            switch kind {
            case "IV=key":
                return Data(key.prefix(16))
            case "序号LE首":
                iv[0] = UInt8(idx & 0xFF); iv[1] = UInt8((idx >> 8) & 0xFF)
                iv[2] = UInt8((idx >> 16) & 0xFF); iv[3] = UInt8((idx >> 24) & 0xFF)
            case "序号LE尾":
                iv[12] = UInt8(idx & 0xFF); iv[13] = UInt8((idx >> 8) & 0xFF)
                iv[14] = UInt8((idx >> 16) & 0xFF); iv[15] = UInt8((idx >> 24) & 0xFF)
            case "序号BE尾":
                iv[12] = UInt8((idx >> 24) & 0xFF); iv[13] = UInt8((idx >> 16) & 0xFF)
                iv[14] = UInt8((idx >> 8) & 0xFF); iv[15] = UInt8(idx & 0xFF)
            case "帧头首16":
                for i in 0..<min(16, headerLen) where head + i < bytes.count {
                    iv[i] = bytes[head + i]
                }
            case "帧头尾16":
                let s = head + max(0, headerLen - 16)
                for i in 0..<16 where s + i < bytes.count { iv[i] = bytes[s + i] }
            case "帧头@0", "帧头@4", "帧头@8":
                let off = kind == "帧头@0" ? 0 : kind == "帧头@4" ? 4 : 8
                for i in 0..<16 where head + off + i < bytes.count {
                    iv[i] = bytes[head + off + i]
                }
            case "帧头尾8重复":
                let st = head + max(0, headerLen - 8)
                for i in 0..<16 where st + (i % 8) < bytes.count {
                    iv[i] = bytes[st + (i % 8)]
                }
            case "MD5(key+序号)":
                var d = key; d.append(Data(String(idx).utf8))
                return Data(Insecure.MD5.hash(data: d))
            default:
                break
            }
            return Data(iv)
        }
        func decryptFrame(mode: String, ivKind: String, key: Data, idx: Int,
                          chain: Chain, frame: (head: Int, payload: Int, len: Int),
                          limit: Int) -> Data? {
            let payload = data.subdata(in: frame.payload..<(frame.payload + frame.len))
            let iv = makeIV(ivKind, idx: idx, head: frame.head,
                            headerLen: chain.headerLen, key: key)
            switch mode {
            case "CBC帧内IV":
                guard payload.count > 16 else { return nil }
                let c = payload.subdata(in: 16..<payload.count)
                let t = Data(c.prefix(min(c.count, limit) / 16 * 16))
                return aesCBC(data: t, key: key, iv: payload.prefix(16), pkcs7: false)
            case "CBC官方帧布局":
                guard payload.count > 64 else { return nil }
                let c = payload.subdata(in: 64..<payload.count)
                let t = Data(c.prefix(min(c.count, limit) / 16 * 16))
                return aesCBC(data: t, key: key,
                              iv: payload.subdata(in: 4..<20), pkcs7: false)
            case "CBC":
                let t = Data(payload.prefix(min(payload.count, limit) / 16 * 16))
                return aesCBC(data: t, key: key, iv: iv, pkcs7: false)
            case "ECB":
                let t = Data(payload.prefix(min(payload.count, limit) / 16 * 16))
                return aesECB(data: t, key: key, encrypt: false, pkcs7: false)
            case "CTR", "CFB", "OFB":
                let modeCode: CCMode = mode == "CTR" ? CCMode(kCCModeCTR)
                    : mode == "CFB" ? CCMode(kCCModeCFB) : CCMode(kCCModeOFB)
                return aesStream(data: Data(payload.prefix(limit)), key: key,
                                 iv: iv, mode: modeCode)
            case "CBC只解首块", "ECB只解首块", "CBC只解首1K", "CTR只解首1K",
                 "CBC只解首4K", "CTR只解首4K":
                let headLen = mode.hasSuffix("首块") ? 16
                    : mode.hasSuffix("首1K") ? 1024 : 4096
                let encCount = min(payload.count, headLen)
                let enc = Data(payload.prefix(encCount))
                let plainHead: Data?
                if mode.hasPrefix("CBC") {
                    plainHead = aesCBC(data: Data(enc.prefix(encCount / 16 * 16)),
                                       key: key, iv: iv, pkcs7: false)
                } else if mode.hasPrefix("ECB") {
                    plainHead = aesECB(data: Data(enc.prefix(encCount / 16 * 16)),
                                       key: key, encrypt: false, pkcs7: false)
                } else {
                    plainHead = aesStream(data: enc, key: key, iv: iv,
                                          mode: CCMode(kCCModeCTR))
                }
                guard let plainHead else { return nil }
                var out = plainHead
                let restStart = plainHead.count
                if limit > restStart, payload.count > restStart {
                    out.append(payload.subdata(
                        in: restStart..<min(payload.count, limit)))
                }
                return out
            case "XOR":
                let kb = [UInt8](key)
                var b = [UInt8](payload.prefix(limit))
                for i in b.indices { b[i] ^= kb[i % kb.count] }
                return Data(b)
            default:
                return nil
            }
        }
        let ivKinds = ["零IV", "IV=key", "序号LE首", "序号LE尾", "序号BE尾",
                       "帧头首16", "帧头尾16", "MD5(key+序号)",
                       "帧头@0", "帧头@4", "帧头@8", "帧头尾8重复"]
        let modes = ["CBC", "ECB", "CTR", "CFB", "OFB", "XOR",
                     "CBC帧内IV", "CBC官方帧布局",
                     "CBC只解首块", "ECB只解首块", "CBC只解首1K",
                     "CTR只解首1K", "CBC只解首4K", "CTR只解首4K"]
        for chain in chains.prefix(12) {
            for (kname, key) in keys {
                for mode in modes {
                    for ivKind in ivKinds
                    where mode == "CBC" || mode == "CTR" || mode == "CFB"
                        || mode == "OFB" || mode.contains("只解")
                        || ivKind == "零IV" {
                        guard let first = chain.frames.first,
                              let head = decryptFrame(mode: mode, ivKind: ivKind,
                                                      key: key, idx: 0, chain: chain,
                                                      frame: first, limit: 8192),
                              headLooksMedia(head) else { continue }
                        var plain = Data()
                        var ok = true
                        for idx in 0..<min(6, chain.frames.count) {
                            guard let p = decryptFrame(mode: mode, ivKind: ivKind,
                                                       key: key, idx: idx, chain: chain,
                                                       frame: chain.frames[idx],
                                                       limit: Int.max) else {
                                ok = false; break
                            }
                            plain.append(p)
                            if plain.count > 600_000 { break }
                        }
                        guard ok, strictMediaVerdict(plain) != nil else { continue }
                        var full = Data()
                        for idx in chain.frames.indices {
                            guard let p = decryptFrame(mode: mode, ivKind: ivKind,
                                                       key: key, idx: idx, chain: chain,
                                                       frame: chain.frames[idx],
                                                       limit: Int.max) else { break }
                            full.append(p)
                        }
                        guard let verdict = strictMediaVerdict(full) else { continue }
                        let how = "帧链起\(chain.start)头\(chain.headerLen)·\(kname)·\(mode)·\(ivKind)"
                        diag += "\n严格命中 \(how) \(verdict) 共\(chain.frames.count)帧"
                        // AVCC 明文转 Annex B 再交播放层 VT 解码
                        if verdict.contains("AVCC") {
                            for bigEndian in [true, false] {
                                if let annexB = avccToAnnexB(full, bigEndian: bigEndian),
                                   h264Info(annexB) != nil {
                                    return (annexB, how, diag)
                                }
                            }
                        }
                        return (full, how, diag)
                    }
                }
            }
        }
        diag += "\n帧链结论：派生密钥/逐帧IV组合严格验证未命中"
        return (nil, "", diag)
    }

    // MARK: 第三十二版 载荷子结构深挖
    // 第三十一版实测：首帧载荷头32 未解密 c8 f6 31 c7 a2 01 00 00
    // 00...00(11个零) 4a 48 f6 62... —— a2 01 00 00 与零串是明文子头，
    // 加密不是整段。本版：①多帧载荷头/零串/原始标记统计定子结构；
    // ②解密起始偏移 0..32 × CBC/CTR/CFB/OFB/ECB × IV(帧头前16/零/
    // 载荷首16/mediaKey) × 密钥(mediaKey/fileKey/localKey/MD5/XOR对/
    // MD5(key±IV)/帧头前16当钥匙)；③RC4/3DES/XOR 重复密钥。
    // 明文判定含子头后偏移处的 JPEG/Annex B/AVCC，命中再严格验证多帧。

    static func mediaPayloadDeepParse(data: Data, mediaKey: String, fileKey: String,
                                      extraKeys: [(name: String, value: String)] = [])
        -> (plain: Data?, how: String, diag: String) {
        let bytes = [UInt8](data)
        func u32le(_ o: Int) -> Int {
            guard o >= 0, o + 4 <= bytes.count else { return -1 }
            return Int(UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8
                       | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24)
        }
        // 固定帧链：40 起 / 24 帧头（16 IV + 类型 + 长度）/ 载荷
        var frames: [(head: Int, type: Int, payload: Int, len: Int)] = []
        var pos = 40
        while pos + 24 <= bytes.count, frames.count < 2000 {
            let len = u32le(pos + 20)
            guard len >= 16, len <= 2_000_000,
                  pos + 24 + len <= bytes.count else { break }
            frames.append((pos, u32le(pos + 16), pos + 24, len))
            pos += 24 + len
        }
        var diag = "载荷深挖：帧 \(frames.count) 尾余 \(bytes.count - pos)"
        guard frames.count >= 10, let first = frames.first else {
            return (nil, "", diag + "\n帧链不成立，跳过")
        }
        func hex(_ slice: ArraySlice<UInt8>) -> String {
            slice.map { String(format: "%02x", $0) }.joined(separator: " ")
        }
        for (i, f) in frames.prefix(5).enumerated() {
            diag += "\n帧\(i) 类型\(f.type) 长\(f.len) 载荷头48 "
                + hex(bytes[f.payload..<min(bytes.count, f.payload + 48)])
        }
        // 首帧载荷零串（>=6）位置：明文子头/未加密区间的指纹
        var zeroRuns: [String] = []
        var runStart = -1
        for i in 0..<first.len {
            if bytes[first.payload + i] == 0 {
                if runStart < 0 { runStart = i }
            } else {
                if runStart >= 0, i - runStart >= 6, zeroRuns.count < 20 {
                    zeroRuns.append("@\(runStart)长\(i - runStart)")
                }
                runStart = -1
            }
        }
        diag += "\n首帧载荷零串>=6 共\(zeroRuns.count) \(zeroRuns.joined(separator: " "))"
        // 全文件原始标记计数：若有明文区间会异常偏高
        var soi = 0, eoi = 0, startCode = 0
        for i in 0..<(bytes.count - 3) {
            if bytes[i] == 0xFF, bytes[i + 1] == 0xD8 { soi += 1 }
            if bytes[i] == 0xFF, bytes[i + 1] == 0xD9 { eoi += 1 }
            if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 0,
               bytes[i + 3] == 1 { startCode += 1 }
        }
        diag += "\n原始标记 SOI\(soi) EOI\(eoi) 起始码\(startCode)"
        // 首帧载荷重复 16 字节块（ECB 指纹）
        var blockSeen = Set<[UInt8]>()
        var dupBlocks = 0
        var bi = 0
        while bi + 16 <= first.len {
            let block = Array(bytes[(first.payload + bi)..<(first.payload + bi + 16)])
            if blockSeen.contains(block) { dupBlocks += 1 }
            blockSeen.insert(block)
            bi += 16
        }
        diag += "\n首帧重复16B块 \(dupBlocks)/\(first.len / 16)"

        func mediaAtHead(_ d: Data) -> Bool {
            if avccHeadLooksMedia(d) { return true }
            for off in stride(from: 4, through: 64, by: 4) where d.count > off + 16 {
                if avccHeadLooksMedia(d.subdata(in: off..<d.count)) { return true }
            }
            let b = [UInt8](d.prefix(512))
            for i in b.indices.dropLast() {
                if b[i] == 0xFF, b[i + 1] == 0xD8,
                   i + 2 < b.count, b[i + 2] == 0xFF { return true }
                if i + 4 < b.count, b[i] == 0, b[i + 1] == 0, b[i + 2] == 0,
                   b[i + 3] == 1, [1, 5, 6, 7, 8, 9].contains(Int(b[i + 4] & 0x1F)),
                   b[i + 4] & 0x80 == 0 { return true }
            }
            return false
        }

        let mk = Data(mediaKey.utf8), fk = Data(fileKey.utf8)
        var localKey = Data()
        for e in extraKeys where e.name.contains("localKey") {
            localKey = Data(e.value.trimmingCharacters(in: .whitespaces).utf8)
        }
        func xorKey(_ a: Data, _ b: Data) -> Data? {
            guard a.count == 16, b.count == 16 else { return nil }
            return Data(zip(a, b).map { $0 ^ $1 })
        }
        // 密钥候选（IV 相关派生在逐帧时算，这里先放固定密钥）
        var fixedKeys: [(String, Data)] = []
        func addFixed(_ name: String, _ key: Data?) {
            guard let key, [16, 24, 32].contains(key.count),
                  !fixedKeys.contains(where: { $0.1 == key }) else { return }
            fixedKeys.append((name, key))
        }
        addFixed("mediaKey", mk); addFixed("fileKey", fk); addFixed("localKey", localKey)
        addFixed("mediaKey-MD5", Data(Insecure.MD5.hash(data: mk)))
        addFixed("fileKey-MD5", Data(Insecure.MD5.hash(data: fk)))
        if !localKey.isEmpty {
            addFixed("localKey-MD5", Data(Insecure.MD5.hash(data: localKey)))
        }
        addFixed("mk^lk", xorKey(mk, localKey))
        addFixed("mk^fk", xorKey(mk, fk))
        addFixed("fk^lk", xorKey(fk, localKey))

        // 单帧解密：combo 描述 (密钥名, 模式, IV名, 起始偏移)
        func decryptPayload(frame: (head: Int, type: Int, payload: Int, len: Int),
                            keyName: String, mode: String, ivName: String,
                            offset: Int, limit: Int) -> Data? {
            guard offset < frame.len else { return nil }
            let frameIV = data.subdata(in: frame.head..<(frame.head + 16))
            let cipher = data.subdata(
                in: (frame.payload + offset)..<(frame.payload
                    + min(frame.len, offset + limit)))
            let key: Data
            switch keyName {
            case "帧头前16当钥匙": key = frameIV
            case "MD5(mk+IV)":
                var d = mk; d.append(frameIV)
                key = Data(Insecure.MD5.hash(data: d))
            case "MD5(IV+mk)":
                var d = frameIV; d.append(mk)
                key = Data(Insecure.MD5.hash(data: d))
            default:
                guard let k = fixedKeys.first(where: { $0.0 == keyName })?.1
                else { return nil }
                key = k
            }
            let iv: Data
            switch ivName {
            case "帧头前16": iv = frameIV
            case "载荷首16":
                iv = data.subdata(in: frame.payload..<(frame.payload + 16))
            case "mediaKey": iv = Data(mk.prefix(16))
            default: iv = Data(count: 16)
            }
            switch mode {
            case "CBC":
                return aesCBC(data: Data(cipher.prefix(cipher.count / 16 * 16)),
                              key: key, iv: iv, pkcs7: false)
            case "ECB":
                return aesECB(data: Data(cipher.prefix(cipher.count / 16 * 16)),
                              key: key, encrypt: false, pkcs7: false)
            case "CTR", "CFB", "OFB":
                let code: CCMode = mode == "CTR" ? CCMode(kCCModeCTR)
                    : mode == "CFB" ? CCMode(kCCModeCFB) : CCMode(kCCModeOFB)
                return aesStream(data: cipher, key: key, iv: iv, mode: code)
            case "XOR":
                let kb = [UInt8](key)
                var b = [UInt8](cipher)
                for i in b.indices { b[i] ^= kb[i % kb.count] }
                return Data(b)
            case "RC4":
                return rc4(data: cipher, key: key)
            case "3DES-CBC":
                var k24 = key
                if k24.count == 16 { k24.append(key.prefix(8)) }
                guard k24.count == 24 else { return nil }
                return des3CBC(data: Data(cipher.prefix(cipher.count / 8 * 8)),
                               key: k24, iv: Data(iv.prefix(8)))
            default:
                return nil
            }
        }

        let keyNames = fixedKeys.map { $0.0 }
            + ["帧头前16当钥匙", "MD5(mk+IV)", "MD5(IV+mk)"]
        let modes = ["CBC", "CTR", "CFB", "OFB", "ECB", "XOR", "RC4", "3DES-CBC"]
        let ivNames = ["帧头前16", "零IV", "载荷首16", "mediaKey"]
        let offsets = [0, 4, 8, 12, 16, 17, 20, 24, 32]
        var tried = 0
        for keyName in keyNames {
            for mode in modes {
                for ivName in ivNames
                where mode == "CBC" || mode == "CTR" || mode == "CFB"
                    || mode == "OFB" || mode == "3DES-CBC" || ivName == "零IV" {
                    for offset in offsets {
                        tried += 1
                        guard let head = decryptPayload(
                            frame: first, keyName: keyName, mode: mode,
                            ivName: ivName, offset: offset, limit: 4096),
                              mediaAtHead(head) else { continue }
                        // 多帧组装严格验证
                        var plain = Data()
                        for f in frames.prefix(8) {
                            guard let p = decryptPayload(
                                frame: f, keyName: keyName, mode: mode,
                                ivName: ivName, offset: offset,
                                limit: Int.max) else { break }
                            plain.append(p)
                        }
                        guard strictMediaVerdict(plain) != nil else { continue }
                        var full = Data()
                        for f in frames {
                            guard let p = decryptPayload(
                                frame: f, keyName: keyName, mode: mode,
                                ivName: ivName, offset: offset,
                                limit: Int.max) else { break }
                            full.append(p)
                        }
                        guard let verdict = strictMediaVerdict(full) else { continue }
                        let how = "载荷深挖·\(keyName)·\(mode)·IV=\(ivName)·偏移\(offset)"
                        diag += "\n严格命中 \(how) \(verdict) 共\(frames.count)帧"
                        if verdict.contains("AVCC") {
                            for bigEndian in [true, false] {
                                if let annexB = avccToAnnexB(full, bigEndian: bigEndian),
                                   h264Info(annexB) != nil {
                                    return (annexB, how, diag)
                                }
                            }
                        }
                        return (full, how, diag)
                    }
                }
            }
        }
        diag += "\n载荷深挖结论：\(tried) 组合未命中"
        return (nil, "", diag)
    }

    static func rc4(data: Data, key: Data) -> Data? {
        guard !key.isEmpty else { return nil }
        var s = [UInt8](0...255)
        let kb = [UInt8](key)
        var j = 0
        for i in 0..<256 {
            j = (j + Int(s[i]) + Int(kb[i % kb.count])) % 256
            s.swapAt(i, j)
        }
        var out = [UInt8](data)
        var a = 0, b = 0
        for i in out.indices {
            a = (a + 1) % 256
            b = (b + Int(s[a])) % 256
            s.swapAt(a, b)
            out[i] ^= s[(Int(s[a]) + Int(s[b])) % 256]
        }
        return Data(out)
    }

    static func des3CBC(data: Data, key: Data, iv: Data) -> Data? {
        guard key.count == 24, iv.count == 8, data.count % 8 == 0 else { return nil }
        var out = Data(count: data.count + 8)
        var outLen = 0
        let status = data.withUnsafeBytes { inPtr in
            key.withUnsafeBytes { keyPtr in
                iv.withUnsafeBytes { ivPtr in
                    out.withUnsafeMutableBytes { outPtr in
                        CCCrypt(CCOperation(kCCDecrypt),
                                CCAlgorithm(kCCAlgorithm3DES), CCOptions(0),
                                keyPtr.baseAddress, key.count, ivPtr.baseAddress,
                                inPtr.baseAddress, data.count,
                                outPtr.baseAddress, data.count + 8, &outLen)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return out.prefix(outLen)
    }

    // MARK: 第三十二版 载荷子结构深挖
    // 第三十一版实测：首帧载荷头32 未解密 c8 f6 31 c7 a2 01 00 00
    // 00...00(11零) 4a 48 f6 62...，a2 01 00 00 与零串是明文子头，
    // 说明载荷非整段加密。本版：①前5帧载荷头48/零串/原始标记统计
    // 定子结构；②偏移解密（子头后起解）、只加密首段、key/IV 换位
    // （帧头前16作key）、密钥派生（mk±IV/localKey XOR/MD5组合）、
    // RC4/3DES。命中仍严格验证。

    static func mediaPayloadDeepParse(data: Data, mediaKey: String,
                                      fileKey: String,
                                      extraKeys: [(name: String, value: String)] = [])
        -> (plain: Data?, how: String, diag: String) {
        let bytes = [UInt8](data)
        func u32le(_ o: Int) -> Int {
            guard o >= 0, o + 4 <= bytes.count else { return -1 }
            return Int(UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8
                       | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24)
        }
        // 定版帧链：40 起，24 帧头（16 IV+类型+长度），176 帧
        var frames: [(head: Int, payload: Int, len: Int, type: Int)] = []
        var pos = 40
        while pos + 24 <= bytes.count, frames.count < 2000 {
            let plen = u32le(pos + 20)
            guard plen >= 16, plen <= 2_000_000,
                  pos + 24 + plen <= bytes.count else { break }
            frames.append((pos, pos + 24, plen, u32le(pos + 16)))
            pos += 24 + plen
        }
        guard frames.count >= 10 else {
            return (nil, "", "载荷深挖：定版帧链解析失败（\(frames.count)帧）")
        }
        var diag = "载荷深挖：\(frames.count)帧 类型分布"
            + Dictionary(grouping: frames, by: { $0.type })
                .map { "\($0.key):\($0.value.count)" }.sorted().joined(separator: ",")
        func hex(_ slice: ArraySlice<UInt8>) -> String {
            slice.map { String(format: "%02x", $0) }.joined(separator: " ")
        }
        for fi in 0..<min(5, frames.count) {
            let f = frames[fi]
            diag += "\n帧\(fi)类型\(f.type)长\(f.len)载荷头48 "
                + hex(bytes[f.payload..<min(bytes.count, f.payload + 48)])
        }
        // 首帧零串与原始标记统计
        let f0 = frames[0]
        var zeroRuns: [String] = []
        var i = f0.payload
        while i < f0.payload + f0.len {
            if bytes[i] == 0 {
                var j = i
                while j < f0.payload + f0.len, bytes[j] == 0 { j += 1 }
                if j - i >= 6, zeroRuns.count < 12 {
                    zeroRuns.append("@\(i - f0.payload)长\(j - i)")
                }
                i = j
            } else { i += 1 }
        }
        diag += "\n首帧零串(≥6) \(zeroRuns.joined(separator: " "))"
        var soi = 0, eoi = 0, startCode = 0
        for k in 0..<(bytes.count - 3) {
            if bytes[k] == 0xFF, bytes[k + 1] == 0xD8 { soi += 1 }
            if bytes[k] == 0xFF, bytes[k + 1] == 0xD9 { eoi += 1 }
            if bytes[k] == 0, bytes[k + 1] == 0, bytes[k + 2] == 0,
               bytes[k + 3] == 1 { startCode += 1 }
        }
        diag += "\n全文件原始标记 SOI\(soi) EOI\(eoi) 起始码\(startCode)"
        // 密钥候选
        var keys: [(String, Data)] = []
        func addKey(_ name: String, _ key: Data?) {
            guard let key, [16, 24, 32].contains(key.count),
                  !keys.contains(where: { $0.1 == key }) else { return }
            keys.append((name, key))
        }
        let iv0 = data.subdata(in: f0.head..<(f0.head + 16))
        addKey("mediaKey", Data(mediaKey.utf8))
        addKey("fileKey", Data(fileKey.utf8))
        addKey("mediaKey-MD5", Data(Insecure.MD5.hash(data: Data(mediaKey.utf8))))
        for e in extraKeys {
            let v = e.value.trimmingCharacters(in: .whitespaces)
            addKey(e.name, Data(v.utf8))
            addKey("\(e.name)-MD5", Data(Insecure.MD5.hash(data: Data(v.utf8))))
        }
        // 派生：mk±帧IV、mk XOR localKey/fileKey
        var mkIV = Data(mediaKey.utf8); mkIV.append(iv0)
        addKey("MD5(mk+帧IV)", Data(Insecure.MD5.hash(data: mkIV)))
        var ivMK = iv0; ivMK.append(Data(mediaKey.utf8))
        addKey("MD5(帧IV+mk)", Data(Insecure.MD5.hash(data: ivMK)))
        let mkBytes = [UInt8](mediaKey.utf8)
        for e in extraKeys + [("fileKey", fileKey)] {
            let ob = [UInt8](e.value.trimmingCharacters(in: .whitespaces).utf8)
            if ob.count == mkBytes.count, mkBytes.count == 16 {
                addKey("mkXOR\(e.name)",
                       Data(zip(mkBytes, ob).map { $0 ^ $1 }))
            }
        }
        func headLooks(_ d: Data) -> Bool {
            if avccHeadLooksMedia(d) { return true }
            let b = [UInt8](d.prefix(512))
            for k in b.indices.dropLast(4) {
                if b[k] == 0xFF, b[k + 1] == 0xD8 { return true }
                if b[k] == 0, b[k + 1] == 0, b[k + 2] == 0, b[k + 3] == 1,
                   [5, 6, 7, 8, 9].contains(Int(b[k + 4] & 0x1F)),
                   b[k + 4] & 0x80 == 0 { return true }
            }
            // AVCC 在子头偏移处
            for off in stride(from: 4, through: 64, by: 4) where d.count > off + 16 {
                if avccHeadLooksMedia(d.subdata(in: off..<d.count)) { return true }
            }
            return false
        }
        // 单帧解密（模式/偏移/部分加密/keyIV换位），limit 截探针
        func decrypt(frame: (head: Int, payload: Int, len: Int, type: Int),
                     mode: String, key: Data, keyName: String,
                     offset: Int, limit: Int) -> Data? {
            let iv = data.subdata(in: frame.head..<(frame.head + 16))
            let start = frame.payload + offset
            let avail = frame.len - offset
            guard avail > 32, start < bytes.count else { return nil }
            let take = min(avail, limit)
            let cipher = data.subdata(in: start..<(start + take))
            let cipherTrim = Data(cipher.prefix(cipher.count / 16 * 16))
            switch mode {
            case "CBC":
                return aesCBC(data: cipherTrim, key: key, iv: iv, pkcs7: false)
            case "CBC零IV":
                return aesCBC(data: cipherTrim, key: key,
                              iv: Data(count: 16), pkcs7: false)
            case "ECB":
                return aesECB(data: cipherTrim, key: key,
                              encrypt: false, pkcs7: false)
            case "CTR", "CFB", "OFB", "CFB8":
                let code: CCMode = mode == "CTR" ? CCMode(kCCModeCTR)
                    : mode == "CFB" ? CCMode(kCCModeCFB)
                    : mode == "OFB" ? CCMode(kCCModeOFB) : CCMode(kCCModeCFB8)
                return aesStream(data: cipher, key: key, iv: iv, mode: code)
            case "换位CBC": // 帧头前16 作 key，mediaKey 作 IV
                return aesCBC(data: cipherTrim, key: iv,
                              iv: Data(mediaKey.utf8).prefix(16), pkcs7: false)
            case "换位CTR":
                return aesStream(data: cipher, key: iv,
                                 iv: Data(mediaKey.utf8).prefix(16),
                                 mode: CCMode(kCCModeCTR))
            case "RC4":
                return rc4(data: cipher, key: key)
            case "3DES-CBC":
                let k24 = Data((key + key.prefix(8)).prefix(24))
                return des3CBC(data: Data(cipher.prefix(cipher.count / 8 * 8)),
                               key: k24, iv: iv.prefix(8))
            case "XOR":
                let kb = [UInt8](key)
                var b = [UInt8](cipher)
                for k in b.indices { b[k] ^= kb[k % kb.count] }
                return Data(b)
            default:
                return nil
            }
        }
        let modes = ["CBC", "CBC零IV", "ECB", "CTR", "CFB", "OFB", "CFB8",
                     "换位CBC", "换位CTR", "RC4", "3DES-CBC", "XOR"]
        let offsets = [0, 4, 8, 12, 16, 17, 20, 24, 32, 40, 48, 64]
        for offset in offsets {
            for mode in modes {
                for (kname, key) in keys
                where !(mode.hasPrefix("换位") && kname != "mediaKey") {
                    guard let head = decrypt(frame: f0, mode: mode, key: key,
                                             keyName: kname, offset: offset,
                                             limit: 8192),
                          headLooks(head) else { continue }
                    // 组前 6 帧严格验，再整段
                    var plain = Data(); var ok = true
                    for idx in 0..<min(6, frames.count) {
                        guard let p = decrypt(frame: frames[idx], mode: mode,
                                              key: key, keyName: kname,
                                              offset: offset,
                                              limit: Int.max) else {
                            ok = false; break
                        }
                        plain.append(p)
                        if plain.count > 600_000 { break }
                    }
                    guard ok, strictMediaVerdict(plain) != nil else { continue }
                    var full = Data()
                    for idx in frames.indices {
                        guard let p = decrypt(frame: frames[idx], mode: mode,
                                              key: key, keyName: kname,
                                              offset: offset,
                                              limit: Int.max) else { break }
                        full.append(p)
                    }
                    guard let verdict = strictMediaVerdict(full) else { continue }
                    let how = "载荷深挖·偏移\(offset)·\(kname)·\(mode)"
                    diag += "\n严格命中 \(how) \(verdict) 共\(frames.count)帧"
                    if verdict.contains("AVCC") {
                        for bigEndian in [true, false] {
                            if let annexB = avccToAnnexB(full, bigEndian: bigEndian),
                               h264Info(annexB) != nil {
                                return (annexB, how, diag)
                            }
                        }
                    }
                    return (full, how, diag)
                }
            }
        }
        // 只加密首段：首 N 字节解密 + 其余明文，整帧拼接验
        for encLen in [16, 32, 64, 128, 256, 512, 1024, 2048, 4096] {
            for mode in ["CBC", "CTR", "CFB", "OFB", "ECB"] {
                for (kname, key) in keys.prefix(6) {
                    func partial(_ frame: (head: Int, payload: Int, len: Int, type: Int),
                                 limit: Int) -> Data? {
                        guard let head = decrypt(frame: frame, mode: mode,
                                                 key: key, keyName: kname,
                                                 offset: 0, limit: encLen)
                        else { return nil }
                        var out = head
                        let rest = min(frame.len, limit)
                        if rest > head.count {
                            let lo = frame.payload + head.count
                            let hi = frame.payload + rest
                            out.append(data.subdata(in: lo..<hi))
                        }
                        return out
                    }
                    guard let head = partial(f0, limit: 8192),
                          headLooks(head) else { continue }
                    var plain = Data(); var ok = true
                    for idx in 0..<min(6, frames.count) {
                        guard let p = partial(frames[idx], limit: Int.max)
                        else { ok = false; break }
                        plain.append(p)
                        if plain.count > 600_000 { break }
                    }
                    guard ok, strictMediaVerdict(plain) != nil else { continue }
                    var full = Data()
                    for idx in frames.indices {
                        guard let p = partial(frames[idx], limit: Int.max)
                        else { break }
                        full.append(p)
                    }
                    guard let verdict = strictMediaVerdict(full) else { continue }
                    let how = "载荷深挖·只加密首\(encLen)·\(kname)·\(mode)"
                    diag += "\n严格命中 \(how) \(verdict) 共\(frames.count)帧"
                    return (full, how, diag)
                }
            }
        }
        diag += "\n载荷深挖结论：偏移/部分加密/换位/派生/RC4/3DES 均未命中"
        return (nil, "", diag)
    }

    static func rc4(data: Data, key: Data) -> Data? {
        var cryptor: CCCryptorRef? = nil
        let status = key.withUnsafeBytes { keyPtr in
            CCCryptorCreate(CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmRC4), CCOptions(0),
                            keyPtr.baseAddress, key.count, nil, &cryptor)
        }
        guard status == kCCSuccess, let cryptor else { return nil }
        defer { CCCryptorRelease(cryptor) }
        var out = Data(count: data.count + 16); var outLen = 0
        let upd = data.withUnsafeBytes { inPtr in
            out.withUnsafeMutableBytes { outPtr in
                CCCryptorUpdate(cryptor, inPtr.baseAddress, data.count,
                                outPtr.baseAddress, data.count + 16, &outLen)
            }
        }
        guard upd == kCCSuccess else { return nil }
        return out.prefix(outLen)
    }

    static func des3CBC(data: Data, key: Data, iv: Data) -> Data? {
        guard key.count == 24, iv.count == 8, data.count % 8 == 0 else { return nil }
        var out = Data(count: data.count + 8); var outLen = 0
        let status = data.withUnsafeBytes { inPtr in
            key.withUnsafeBytes { keyPtr in
                iv.withUnsafeBytes { ivPtr in
                    out.withUnsafeMutableBytes { outPtr in
                        CCCrypt(CCOperation(kCCDecrypt),
                                CCAlgorithm(kCCAlgorithm3DES), CCOptions(0),
                                keyPtr.baseAddress, key.count,
                                ivPtr.baseAddress,
                                inPtr.baseAddress, data.count,
                                outPtr.baseAddress, data.count + 8, &outLen)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return out.prefix(outLen)
    }

    static func aesStream(data: Data, key: Data, iv: Data, mode: CCMode) -> Data? {
        var cryptor: CCCryptorRef? = nil
        let status = key.withUnsafeBytes { keyPtr in
            iv.withUnsafeBytes { ivPtr in
                CCCryptorCreateWithMode(CCOperation(kCCDecrypt), mode,
                                        CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding),
                                        ivPtr.baseAddress, keyPtr.baseAddress, key.count,
                                        nil, 0, 0, CCModeOptions(0), &cryptor)
            }
        }
        guard status == kCCSuccess, let cryptor else { return nil }
        defer { CCCryptorRelease(cryptor) }
        var out = Data(count: data.count + 16); var outLen = 0
        let upd = data.withUnsafeBytes { inPtr in
            out.withUnsafeMutableBytes { outPtr in
                CCCryptorUpdate(cryptor, inPtr.baseAddress, data.count,
                                outPtr.baseAddress, data.count + 16, &outLen)
            }
        }
        guard upd == kCCSuccess else { return nil }
        var finLen = 0
        let fin = out.withUnsafeMutableBytes { outPtr in
            CCCryptorFinal(cryptor, outPtr.baseAddress?.advanced(by: outLen), 16, &finLen)
        }
        guard fin == kCCSuccess else { return nil }
        return out.prefix(outLen + finLen)
    }

    static func aesCBC(data: Data, key: Data, iv: Data, pkcs7: Bool = true) -> Data? {
        guard [16, 24, 32].contains(key.count), iv.count == 16,
              data.count % kCCBlockSizeAES128 == 0 else { return nil }
        var out = Data(count: data.count + kCCBlockSizeAES128)
        var outLen = 0
        let status = data.withUnsafeBytes { inPtr in
            key.withUnsafeBytes { keyPtr in
                iv.withUnsafeBytes { ivPtr in
                    out.withUnsafeMutableBytes { outPtr in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(pkcs7 ? kCCOptionPKCS7Padding : 0),
                                keyPtr.baseAddress, key.count, ivPtr.baseAddress,
                                inPtr.baseAddress, data.count,
                                outPtr.baseAddress, data.count + kCCBlockSizeAES128,
                                &outLen)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return out.prefix(outLen)
    }
}
