import Foundation
import CryptoKit
import CommonCrypto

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
                                     fileKey: String) -> [(name: String, plain: Data)] {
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

    // MARK: 第二十五版 事件视频容器解析
    // 实测：25 个整文件 AES 变体全不命中，未解密头 01 00 00 00 00 02 00，
    // 文件长 mod16=8（非整文件 CBC）。官方文档只有整文件 4+16IV+44 布局，
    // 无帧容器格式说明。逐路试：CTR/CFB/OFB 流模式、重复 64 字节头分段
    // 逐段 CBC、长度字段链式行走；全不命中返回结构探针（SOI/EOI 分布、
    // 重复帧头偏移、头尾 hex）供下轮定性。
    static func mediaContainerParse(data: Data, mediaKey: String, fileKey: String)
        -> (plain: Data?, how: String, diag: String) {
        let bytes = [UInt8](data)
        func hex(_ slice: ArraySlice<UInt8>) -> String {
            slice.map { String(format: "%02x", $0) }.joined(separator: " ")
        }
        func soiCount(_ b: [UInt8]) -> Int {
            var n = 0; var i = 0
            while i + 1 < b.count { if b[i] == 0xFF && b[i + 1] == 0xD8 { n += 1; i += 2 } else { i += 1 } }
            return n
        }
        func looksMedia(_ d: Data) -> Bool {
            let b = [UInt8](d.prefix(8192))
            if b.count > 8, Array(b[4..<8]) == [UInt8]("ftyp".utf8) { return true }
            return soiCount([UInt8](d)) > 1
        }
        var diag = "容器探针：长 \(data.count) mod16=\(data.count % 16)"
        diag += "\n头64 \(hex(bytes.prefix(64)))"
        diag += "\n尾32 \(hex(bytes.suffix(32)))"
        diag += "\n原始 SOI \(soiCount(bytes)) 个"

        // 第二十六版：头字段解析。头64 实测：首字节 01，其后 u32 LE 字段
        // [0,2,20,864,480,0,105,16,0,8000]（帧率20/宽864/高480/帧数105/
        // 采样8000），即 1+10*4=41 字节容器头，41 起为加密帧数据。
        // 以 41 为首选起点逐组合探针（先解前64KB，SOI在头/多SOI为命中，
        // 再整段解），模式 CTR/CFB/OFB/CFB8/CBC/ECB/XOR，IV 多来源。
        if bytes.count > 41, bytes[0] == 1 {
            func u32le(_ o: Int) -> Int {
                Int(bytes[o]) | Int(bytes[o+1]) << 8 | Int(bytes[o+2]) << 16 | Int(bytes[o+3]) << 24
            }
            let fields = (0..<10).map { u32le(1 + $0 * 4) }
            diag += "\n容器头41字段 \(fields.map(String.init).joined(separator: ","))"
            func eoiCount(_ b: [UInt8]) -> Int {
                var n = 0; var i = 0
                while i + 1 < b.count { if b[i] == 0xFF && b[i+1] == 0xD9 { n += 1; i += 2 } else { i += 1 } }
                return n
            }
            func probeHit(_ d: Data) -> Bool {
                let b = [UInt8](d)
                if b.count > 8, Array(b[4..<8]) == [UInt8]("ftyp".utf8) { return true }
                if b.count > 2, b[0] == 0xFF, b[1] == 0xD8 { return true }
                return soiCount(b) >= 3 && eoiCount(b) >= 3
            }
            let keyList: [(String, Data)] = [
                ("mediaKey", Data(mediaKey.utf8)), ("fileKey", Data(fileKey.utf8)),
                ("mediaKey-MD5", Data(Insecure.MD5.hash(data: Data(mediaKey.utf8))))]
            let ivList: [(String, Data)] = [
                ("零IV", Data(count: 16)),
                ("IV=mediaKey", Data(mediaKey.utf8).prefix(16)),
                ("IV=fileKey", Data(fileKey.utf8).prefix(16)),
                ("IV@1", data.subdata(in: 1..<17)),
                ("IV@25", data.subdata(in: 25..<41))]
            let streamModes: [(String, CCMode)] = [("CTR", CCMode(kCCModeCTR)),
                ("CFB", CCMode(kCCModeCFB)), ("OFB", CCMode(kCCModeOFB)),
                ("CFB8", CCMode(kCCModeCFB8))]
            for start in [41, 40, 42, 44, 48, 56, 64] where bytes.count > start + 4096 {
                let cipherAll = data.subdata(in: start..<bytes.count)
                let probeLen = min(cipherAll.count, 65536)
                let probe = cipherAll.prefix(probeLen)
                for (kname, key) in keyList where [16, 24, 32].contains(key.count) {
                    // XOR 重复密钥
                    let kb = [UInt8](key)
                    var xored = [UInt8](probe)
                    for i in xored.indices { xored[i] ^= kb[i % kb.count] }
                    if probeHit(Data(xored)) {
                        var full = [UInt8](cipherAll)
                        for i in full.indices { full[i] ^= kb[i % kb.count] }
                        let plain = Data(full)
                        diag += "\n命中 帧头\(start)·\(kname)·XOR SOI \(soiCount(full)) EOI \(eoiCount(full))"
                        return (plain, "帧头\(start)·\(kname)·XOR", diag)
                    }
                    for (ivName, iv) in ivList where iv.count == 16 {
                        for (mname, mode) in streamModes {
                            guard let pp = aesStream(data: Data(probe), key: key, iv: iv, mode: mode),
                                  probeHit(pp),
                                  let plain = aesStream(data: cipherAll, key: key, iv: iv, mode: mode)
                            else { continue }
                            let pb = [UInt8](plain)
                            diag += "\n命中 帧头\(start)·\(kname)·\(mname)·\(ivName) SOI \(soiCount(pb)) EOI \(eoiCount(pb)) 首帧长\(pb.firstIndex(of: 0xD9) ?? -1)"
                            return (plain, "帧头\(start)·\(kname)·\(mname)·\(ivName)", diag)
                        }
                        // CBC/ECB（探针取整块）
                        let probeTrim = Data(probe.prefix(probeLen / 16 * 16))
                        let allTrim = Data(cipherAll.prefix(cipherAll.count / 16 * 16))
                        for (mname, pp, full) in [
                            ("CBC", aesCBC(data: probeTrim, key: key, iv: iv, pkcs7: false),
                             aesCBC(data: allTrim, key: key, iv: iv, pkcs7: false)),
                            ("ECB", aesECB(data: probeTrim, key: key, encrypt: false, pkcs7: false),
                             aesECB(data: allTrim, key: key, encrypt: false, pkcs7: false))] {
                            guard let pp, probeHit(pp), let plain = full else { continue }
                            let pb = [UInt8](plain)
                            diag += "\n命中 帧头\(start)·\(kname)·\(mname)·\(ivName) SOI \(soiCount(pb)) EOI \(eoiCount(pb))"
                            return (plain, "帧头\(start)·\(kname)·\(mname)·\(ivName)", diag)
                        }
                    }
                }
            }
            diag += "\n帧头41逐组合探针未命中"
        }
        // 重复帧头模式：文件头 4 字节再次出现的偏移
        if bytes.count > 8 {
            let pat = Array(bytes[0..<4]); var hits: [Int] = []; var i = 4
            while i + 4 <= bytes.count, hits.count < 400 {
                if Array(bytes[i..<(i + 4)]) == pat { hits.append(i); i += 4 } else { i += 1 }
            }
            diag += "\n头4字节复现 \(hits.count) 次，前10偏移 \(hits.prefix(10).map(String.init).joined(separator: ","))"
            if hits.count > 2 {
                let gaps = zip(hits.dropFirst(), hits).map { $0 - $1 }
                diag += " 间隔前10 \(gaps.prefix(10).map(String.init).joined(separator: ","))"
            }
            // 分段逐段官方布局 CBC
            if hits.count > 2 {
                var bounds = [0] + hits + [bytes.count]
                bounds = Array(Set(bounds)).sorted()
                for (kname, key) in [("mediaKey", Data(mediaKey.utf8)), ("fileKey", Data(fileKey.utf8))]
                where [16, 24, 32].contains(key.count) {
                    var plain = Data(); var okSeg = 0
                    for s in 0..<(bounds.count - 1) {
                        let seg = data.subdata(in: bounds[s]..<bounds[s + 1])
                        guard seg.count > 64 else { continue }
                        let iv = seg.subdata(in: 4..<20)
                        let cipher = seg.subdata(in: 64..<seg.count)
                        let trim = cipher.prefix(cipher.count / 16 * 16)
                        if let p = aesCBC(data: Data(trim), key: key, iv: iv, pkcs7: false) {
                            plain.append(p); okSeg += 1
                        }
                    }
                    diag += "\n分段CBC(\(kname)) 段\(bounds.count - 1) 解\(okSeg) SOI \(soiCount([UInt8](plain)))"
                    if looksMedia(plain) {
                        return (plain, "分段逐帧CBC·\(kname)", diag)
                    }
                }
            }
        }
        // 流模式 CTR/CFB/OFB（长度保持，解释 mod16≠0）
        let keys: [(String, Data)] = [("mediaKey", Data(mediaKey.utf8)),
                                      ("fileKey", Data(fileKey.utf8))]
        let modes: [(String, CCMode)] = [("CTR", CCMode(kCCModeCTR)),
                                         ("CFB", CCMode(kCCModeCFB)),
                                         ("OFB", CCMode(kCCModeOFB)),
                                         ("CFB8", CCMode(kCCModeCFB8))]
        for (kname, key) in keys where [16, 24, 32].contains(key.count) {
            for (mname, mode) in modes {
                for (ivName, iv) in [("IV@4", data.count > 20 ? data.subdata(in: 4..<20) : Data(count: 16)),
                                     ("零IV", Data(count: 16))] {
                    for start in [64, 20, 0] where data.count > start + 1024 {
                        let cipher = data.subdata(in: start..<data.count)
                        guard let plain = aesStream(data: cipher, key: key, iv: iv, mode: mode)
                        else { continue }
                        if looksMedia(plain) {
                            diag += "\n命中流模式 \(kname)·\(mname)·\(ivName)·始\(start) SOI \(soiCount([UInt8](plain)))"
                            return (plain, "\(kname)·\(mname)·\(ivName)·始\(start)", diag)
                        }
                    }
                }
            }
        }
        diag += "\n流模式 CTR/CFB/OFB/CFB8 全未命中"
        // 长度字段链式行走：头 64 字节内 u16/u32 LE/BE 逐个试
        func u16(_ o: Int, _ be: Bool) -> Int {
            be ? Int(bytes[o]) << 8 | Int(bytes[o + 1]) : Int(bytes[o]) | Int(bytes[o + 1]) << 8
        }
        func u32(_ o: Int, _ be: Bool) -> Int {
            be ? Int(bytes[o]) << 24 | Int(bytes[o + 1]) << 16 | Int(bytes[o + 2]) << 8 | Int(bytes[o + 3])
               : Int(bytes[o]) | Int(bytes[o + 1]) << 8 | Int(bytes[o + 2]) << 16 | Int(bytes[o + 3]) << 24
        }
        var walks: [String] = []
        for headSize in [8, 12, 16, 20, 24, 32, 40, 48, 64] {
            for lenOff in stride(from: 0, to: headSize - 1, by: 2) {
                for be in [false, true] {
                    for wide in [false, true] where !wide || lenOff + 4 <= headSize {
                        var pos = 0; var frames = 0
                        while pos + headSize <= bytes.count, frames < 2000 {
                            let len = wide ? u32(pos + lenOff, be) : u16(pos + lenOff, be)
                            guard len > 0, len < 2_000_000,
                                  pos + headSize + len <= bytes.count else { break }
                            pos += headSize + len; frames += 1
                        }
                        if frames > 3 {
                            walks.append("头\(headSize)长@\(lenOff)\(wide ? "u32" : "u16")\(be ? "BE" : "LE") 帧\(frames) 终\(pos)/\(bytes.count)")
                        }
                    }
                }
            }
        }
        diag += "\n长度链行走：" + (walks.isEmpty ? "无自洽组合" : walks.prefix(8).joined(separator: "；"))
        return (nil, "", diag)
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
