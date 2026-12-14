import Foundation
import CryptoKit
import CommonCrypto

/// 领克云端只读客户端（v0.4 接通真实数据；v0.5 支持候选密钥自动试签）。
///
/// 接口与签名逻辑移植自开源项目 hotkong/lynkco_cn（MIT 许可）
/// custom_components/lynkco_cn/auth.py 与 const.py，链路为：
///   短信登录 → refreshToken（约30天滑动）
///   → /auth/login/refresh（CA 签名）→ 会话 token
///   → /auth/oauth2/access-code（CA 签名）→ accessCode
///   → gric-api get/token（GRIC 签名）→ 7 天 JWT
///   → gric-hf-api 车况接口（GRIC 签名，密钥由用户在设置页填写）
///
/// CA_KEY / CA_SECRET / APP_CODE 为公开项目 yujiejobs/lynk_sign_docker
/// ql_lynk.py 中公开的 App 级常量，内置于此。GRIC 车辆签名密钥不在
/// 公开项目中，需用户自行提取后填入设置页，只存本机钥匙串。
enum LynkAPIError: LocalizedError {
    case notLoggedIn
    case missingSignKey
    case api(String)
    case http(Int, String)
    case decoding

    var errorDescription: String? {
        switch self {
        case .notLoggedIn:
            return "还没登录领克账号，先点右上角头像登录。"
        case .missingSignKey:
            return "还没填车辆接口签名密钥（32 位十六进制），到设置页填写后才能拉真实车况。"
        case .api(let message):
            return message
        case .http(let code, let body):
            return "请求失败（HTTP \(code)）：\(body)"
        case .decoding:
            return "返回数据解析失败。"
        }
    }
}

final class LynkAPIClient {
    var credentials: LynkCredentials
    /// 凭据变化（登录/续期/车辆信息）时回调，UI 层同步状态；本类同时写钥匙串。
    var onCredentialsChanged: ((LynkCredentials) -> Void)?

    init(credentials: LynkCredentials) {
        self.credentials = credentials
    }

    // MARK: - 常量（来源见文件头注释）

    private static let oauthBase = "https://app-services.lynkco.com.cn"
    private static let gricBase = "https://gric-api.geely.com"
    private static let hfBase = "https://gric-hf-api.geely.com"
    private static let caKey = "204644386"
    private static let caSecret = "QCl7udM3PB9cOIOwquwPglikFQnzJRsX"
    private static let appCode = "3fa3314998bd4195a9fe2df3e85e6a12"
    private static let appId = "GEELYCNCH001M0001"
    private static let statusPath = "/ms-vehicle-status/api/v2.0/vehicle/status/latest"
    private static let statusQuery = "latest=&target=new"
    private static let favoritePath = "/ms-vehicle-core/api/v1.0/vehicle/favorite-vehicles"
    private static let tripPath = "/ms-vehicle-trail/api/v1.0/journalLog/trip/listForPage"
    private static let getTokenPath = "/ms-midground-user/api/v1.0/user/auth/get/token"

    /// 已试签确认的密钥；只有候选时为空，须先经 ensureJWT 试签确认。
    private var signKey: String {
        credentials.confirmedSignKey
    }

    private func persist() {
        credentials.save()
        let snapshot = credentials
        DispatchQueue.main.async { [weak self] in
            self?.onCredentialsChanged?(snapshot)
        }
    }

    // MARK: - 公开 API

    /// 发送短信验证码。sendSms 端点来自安卓包静态分析，参数为推测；
    /// 失败时如实抛错，UI 提示去官方 App 登录页获取验证码。
    func sendSMSCode(phone: String) async throws {
        let path = "/auth/login/sendSms"
        let params = ["mobile": phone]
        var request = makeRequest(base: Self.oauthBase, path: path, params: params, method: "POST")
        applyCAHeaders(&request, method: "POST", path: path, params: params, token: "")
        let json = try await perform(request)
        try checkOAuthCode(json, action: "发送验证码")
    }

    /// 手机号 + 验证码登录。成功后若已填签名密钥，顺带走完续期链并拉车辆信息；
    /// 返回给 UI 显示的结果说明（不含任何凭据）。
    @discardableResult
    func login(phone: String, code: String) async throws -> String {
        if credentials.deviceId.isEmpty {
            credentials.deviceId = UUID().uuidString.lowercased()
        }
        let path = "/auth/login/mobileCodeLogin"
        let params = [
            "deviceId": credentials.deviceId,
            "mobile": phone,
            "verificationCode": code
        ]
        var request = makeRequest(base: Self.oauthBase, path: path, params: params, method: "POST")
        applyCAHeaders(&request, method: "POST", path: path, params: params, token: "")
        let json = try await perform(request)
        try checkOAuthCode(json, action: "登录")
        guard let dto = ((json["data"] as? [String: Any])?["centerTokenDto"] as? [String: Any]),
              let refreshToken = dto["refreshToken"] as? String, !refreshToken.isEmpty else {
            throw LynkAPIError.api("登录返回里没有 refreshToken，请重试。")
        }
        credentials.phone = phone
        credentials.refreshToken = refreshToken
        credentials.accessToken = dto["token"] as? String ?? ""
        credentials.accessTokenExpireAt = Self.doubleValue(dto["expireAt"]) ?? 0
        credentials.refreshExpireAt = Self.doubleValue(dto["refreshExpireAt"]) ?? 0
        credentials.jwt = ""
        persist()

        guard credentials.hasSignKey else {
            return "登录成功。还差车辆接口签名密钥：填到设置页后即可拉真实车况。"
        }
        do {
            _ = try await ensureJWT(forceRenew: true)
            try await fetchVehicleInfo()
            return "登录成功，车辆信息已同步，回车辆页下拉刷新即可看真实车况。"
        } catch {
            return "登录成功，但同步车辆信息失败：\(error.localizedDescription)"
        }
    }

    /// 拉取真实车况。JWT 过期自动续期；网关报 token 类错误时强制续期重试一次。
    func fetchVehicleStatus() async throws -> VehicleStatus {
        guard credentials.isLoggedIn else { throw LynkAPIError.notLoggedIn }
        guard credentials.hasSignKey else { throw LynkAPIError.missingSignKey }
        _ = try await ensureJWT(forceRenew: false)
        if credentials.vin.isEmpty || credentials.vehicleIdentifier.isEmpty {
            try await fetchVehicleInfo()
        }
        var (status, payload) = try await fetchStatusOnce()
        let code = Self.stringValue(payload["code"]) ?? ""
        if status == 401 || ["00A12", "00A06", "00A02"].contains(code) {
            _ = try await ensureJWT(forceRenew: true)
            (status, payload) = try await fetchStatusOnce()
        }
        guard status == 200 else {
            throw LynkAPIError.http(status, Self.shortDescription(payload))
        }
        guard Self.stringValue(payload["code"]) == "0" else {
            throw LynkAPIError.api("车况接口返回 \(Self.stringValue(payload["code"]) ?? "?")：\(Self.stringValue(payload["message"]) ?? "未知错误")（签名密钥不对也会报这个错）")
        }
        guard let data = payload["data"] as? [String: Any] else {
            throw LynkAPIError.decoding
        }
        var result = Self.parseStatus(data)
        result.todayKm = await fetchTodayKm()
        return result
    }

    // MARK: - 续期链（auth.py renew）

    private func ensureJWT(forceRenew: Bool) async throws -> String {
        if !forceRenew, !credentials.jwt.isEmpty, !signKey.isEmpty,
           Self.jwtExpiry(credentials.jwt) - Date().timeIntervalSince1970 > 12 * 3600 {
            return credentials.jwt
        }
        // 会话 token 快过期先 refresh
        let expireMs = credentials.accessTokenExpireAt
        let expireSec = expireMs > 1e12 ? expireMs / 1000 : expireMs
        if credentials.accessToken.isEmpty || expireSec - Date().timeIntervalSince1970 < 300 {
            try await refreshSession()
        }
        let deviceId = credentials.businessDeviceId.isEmpty
            ? credentials.deviceId : credentials.businessDeviceId
        // 候选密钥逐个试签：每个候选换一个新的 accessCode，避免 authCode
        // 被失败请求消耗后连累下一个候选。命中即保存为确认密钥并清空候选。
        let candidates = credentials.signKeyCandidates
        guard !candidates.isEmpty else { throw LynkAPIError.missingSignKey }
        var jwt = ""
        var lastError: Error = LynkAPIError.missingSignKey
        for candidate in candidates {
            do {
                let code = try await fetchAccessCode()
                jwt = try await fetchGRICJWT(accessCode: code, deviceId: deviceId,
                                             signKey: candidate)
                if credentials.vehicleSignKey != candidate
                    || !credentials.vehicleSignKeyCandidates.isEmpty {
                    credentials.vehicleSignKey = candidate
                    credentials.vehicleSignKeyCandidates = []
                }
                break
            } catch {
                lastError = error
            }
        }
        guard !jwt.isEmpty else {
            if candidates.count > 1 {
                throw LynkAPIError.api("试了 \(candidates.count) 个候选密钥都没通过：\(lastError.localizedDescription)")
            }
            throw lastError
        }
        credentials.jwt = jwt
        if credentials.businessDeviceId.isEmpty,
           let claimDevice = Self.jwtClaims(jwt)["deviceId"] as? String, !claimDevice.isEmpty {
            credentials.businessDeviceId = claimDevice
        }
        persist()
        return jwt
    }

    private func refreshSession() async throws {
        let path = "/auth/login/refresh"
        let params = [
            "refreshToken": credentials.refreshToken,
            "deviceId": credentials.deviceId,
            "deviceType": "Android",
            "appVersion": "4.3.1"
        ]
        // 主路径 CA 签名；失败再用 APPCODE 兜底（auth.py _refresh_session）
        var request = makeRequest(base: Self.oauthBase, path: path, params: params, method: "GET")
        applyCAHeaders(&request, method: "GET", path: path, params: params, token: "")
        var json = try await perform(request)
        if Self.stringValue(json["code"]) != "success" {
            var fallback = makeRequest(base: Self.oauthBase, path: path, params: params, method: "GET")
            for (key, value) in Self.appCodeHeaders(deviceId: credentials.deviceId) {
                fallback.setValue(value, forHTTPHeaderField: key)
            }
            json = try await perform(fallback)
        }
        try checkOAuthCode(json, action: "续期")
        guard let dto = ((json["data"] as? [String: Any])?["centerTokenDto"] as? [String: Any]),
              let token = dto["token"] as? String, !token.isEmpty else {
            throw LynkAPIError.api("续期返回里没有会话 token，可能已被官方 App 顶掉，请重新登录。")
        }
        credentials.accessToken = token
        if let rotated = dto["refreshToken"] as? String, !rotated.isEmpty {
            credentials.refreshToken = rotated
        }
        credentials.accessTokenExpireAt = Self.doubleValue(dto["expireAt"]) ?? credentials.accessTokenExpireAt
        credentials.refreshExpireAt = Self.doubleValue(dto["refreshExpireAt"]) ?? credentials.refreshExpireAt
        persist()
    }

    private func fetchAccessCode() async throws -> String {
        let path = "/auth/oauth2/access-code"
        let params = ["scope": "openid", "state": "vehiclenet"]
        var request = makeRequest(base: Self.oauthBase, path: path, params: params, method: "GET")
        applyCAHeaders(&request, method: "GET", path: path, params: params,
                       token: credentials.accessToken)
        let json = try await perform(request)
        guard let code = (json["data"] as? [String: Any])?["accessCode"] as? String,
              !code.isEmpty else {
            throw LynkAPIError.api("换取授权码失败：\(Self.stringValue(json["message"]) ?? Self.shortDescription(json))")
        }
        return code
    }

    private func fetchGRICJWT(accessCode: String, deviceId: String,
                              signKey: String) async throws -> String {
        let body = "{\"authCode\":\"\(accessCode)\",\"identityType\":\"1\"}"
        var headers = Self.gricHeaders(deviceId: deviceId)
        headers["x-signature"] = gricSign(method: "POST", path: Self.getTokenPath,
                                          headers: headers, body: body, signKey: signKey)
        headers["accept"] = "application/json"
        headers["content-type"] = "application/json"
        var request = makeRequest(base: Self.gricBase, path: Self.getTokenPath,
                                  params: [:], method: "POST")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.httpBody = Data(body.utf8)
        let json = try await perform(request)
        guard Self.stringValue(json["code"]) == "0",
              let token = (json["data"] as? [String: Any])?["accessToken"] as? String,
              !token.isEmpty else {
            throw LynkAPIError.api("换取 JWT 失败：\(Self.stringValue(json["message"]) ?? Self.shortDescription(json))（签名密钥不对也会失败）")
        }
        return token
    }

    private func fetchVehicleInfo() async throws {
        let deviceId = credentials.businessDeviceId.isEmpty
            ? credentials.deviceId : credentials.businessDeviceId
        var headers = Self.gricHeaders(deviceId: deviceId)
        headers["authorization"] = credentials.jwt
        headers["x-signature"] = gricSign(method: "GET", path: Self.favoritePath,
                                          headers: headers, body: "", signKey: signKey)
        headers["accept"] = "application/json"
        var request = makeRequest(base: Self.gricBase, path: Self.favoritePath,
                                  params: [:], method: "GET")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let json = try await perform(request)
        let payload = json["data"]
        let items: [[String: Any]]
        if let list = payload as? [[String: Any]] {
            items = list
        } else if let dict = payload as? [String: Any],
                  let list = dict["data"] as? [[String: Any]] {
            items = list
        } else {
            items = []
        }
        guard let car = items.first(where: { ($0["defaultCarFlag"] as? Bool) == true }) ?? items.first,
              let vin = car["vin"] as? String, !vin.isEmpty,
              let seriesCode = car["seriesCode"] as? String, !seriesCode.isEmpty else {
            throw LynkAPIError.api("车辆列表为空或缺 seriesCode，无法拉车况。")
        }
        credentials.vin = vin
        credentials.seriesCode = seriesCode
        credentials.plate = car["plateNo"] as? String ?? ""
        credentials.vehicleSeries = Data(seriesCode.utf8).base64EncodedString()
        credentials.vehicleIdentifier = Self.vehicleIdentifier(vin: vin)
        persist()
    }

    // MARK: - 车况 / 行程

    private func fetchStatusOnce() async throws -> (Int, [String: Any]) {
        let deviceId = credentials.businessDeviceId.isEmpty
            ? credentials.deviceId : credentials.businessDeviceId
        // const.py build_headers：BASE_HEADERS + 业务头，全部参与签名
        var headers: [String: String] = [
            "accept-language": "zh_CN",
            "x-app-id": Self.appId,
            "x-app-version": "4.3.1",
            "x-device-brand": "xiaomi",
            "x-device-model": "MI5X",
            "x-device-os-version": "Android 8.1.0 (API 27)",
            "x-platform": "Android",
            "x-sales-platform": "LYNKCO",
            "x-tenant-id": "LYNKCO",
            "x-tsp-platform": "2",
            "x-vehicle-brand": "LYNKCO",
            "authorization": credentials.jwt,
            "x-device-id": deviceId,
            "x-vehicle-identifier": credentials.vehicleIdentifier,
            "x-vehicle-series": credentials.vehicleSeries,
            "x-api-signature-nonce": UUID().uuidString.lowercased(),
            "x-api-signature-version": "2.1",
            "x-timestamp": String(Int(Date().timeIntervalSince1970 * 1000))
        ]
        var lines = headers.keys.sorted().map { "\($0):\(headers[$0]!)" }
        lines.append(Self.statusQuery)
        lines.append("GET")
        lines.append(Self.statusPath)
        headers["x-signature"] = Self.hmacBase64(key: signKey, message: lines.joined(separator: "\n"))

        guard let url = URL(string: Self.hfBase + Self.statusPath + "?" + Self.statusQuery) else {
            throw LynkAPIError.decoding
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 25
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        // 网关校验 Accept 长度（aiohttp 默认 */* 会被拒），给足长度的合法值
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Accept")
        request.setValue("okhttp/3.12.6", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (status, json)
    }

    /// 今日里程（行程接口汇总）。附加信息，失败返回 nil 不影响车况。
    /// 注意 auth.py fetch_trips 的两个坑：POST body 不参与签名、不发 content-type。
    private func fetchTodayKm() async -> Double? {
        let deviceId = credentials.businessDeviceId.isEmpty
            ? credentials.deviceId : credentials.businessDeviceId
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: Date())
        let startMs = Int(startOfDay.timeIntervalSince1970 * 1000)
        let endMs = Int(Date().timeIntervalSince1970 * 1000)
        let body = "{\"current\":1,\"endTime\":\(endMs),\"lastId\":0,\"pageSize\":20,\"startTime\":\(startMs),\"version\":1}"
        var headers = Self.gricHeaders(deviceId: deviceId)
        headers["x-vehicle-identifier"] = credentials.vehicleIdentifier
        headers["x-vehicle-series"] = credentials.vehicleSeries
        headers["authorization"] = credentials.jwt
        headers["x-signature"] = gricSign(method: "POST", path: Self.tripPath,
                                          headers: headers, body: "", signKey: signKey)
        headers["accept"] = "application/json"
        var request = makeRequest(base: Self.hfBase, path: Self.tripPath,
                                  params: [:], method: "POST")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.httpBody = Data(body.utf8)
        guard let json = try? await perform(request),
              Self.stringValue(json["code"]) == "0",
              let payload = json["data"] as? [String: Any],
              let trips = payload["data"] as? [[String: Any]] else {
            return nil
        }
        let today = trips.filter { (Self.doubleValue($0["startTime"]) ?? 0) >= Double(startMs) }
        guard !today.isEmpty else { return 0 }
        return today.reduce(0) { $0 + (Self.doubleValue($1["traveledDistance"]) ?? 0) }
    }

    // MARK: - 签名

    /// auth.py _ca_headers：x-ca-key/nonce/timestamp（+token）参与签名。
    private func applyCAHeaders(_ request: inout URLRequest, method: String, path: String,
                                params: [String: String], token: String) {
        var signed: [String: String] = [
            "x-ca-key": Self.caKey,
            "x-ca-nonce": UUID().uuidString.uppercased(),
            "x-ca-timestamp": String(Int(Date().timeIntervalSince1970 * 1000))
        ]
        if !token.isEmpty { signed["token"] = token }
        let query = params.keys.sorted().map { "\($0)=\(params[$0]!)" }.joined(separator: "&")
        let url = query.isEmpty ? path : "\(path)?\(query)"
        var parts = [method, "application/json; charset=utf-8", "", "", ""]
        parts += signed.keys.sorted().map { "\($0):\(signed[$0]!)" }
        parts.append(url)
        let signature = Self.hmacBase64(key: Self.caSecret, message: parts.joined(separator: "\n"))
        for (key, value) in signed { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue(signature, forHTTPHeaderField: "x-ca-signature")
        request.setValue(signed.keys.sorted().joined(separator: ","),
                         forHTTPHeaderField: "x-ca-signature-headers")
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "accept")
        request.setValue("1", forHTTPHeaderField: "ca_version")
        request.setValue("okhttp/3.12.6", forHTTPHeaderField: "user-agent")
        request.setValue("Android", forHTTPHeaderField: "publicplatform")
        request.setValue(Self.appId, forHTTPHeaderField: "x-app-id")
        request.setValue("4.3.1", forHTTPHeaderField: "x-app-version")
    }

    private static func appCodeHeaders(deviceId: String) -> [String: String] {
        [
            "Authorization": "APPCODE \(appCode)",
            "accept": "application/json",
            "content-type": "application/json; charset=UTF-8",
            "publicplatform": "Android",
            "user-agent": "okhttp/3.12.6",
            "token": "",
            "gl_dev_id": deviceId,
            "appversioncode": "4.3.1",
            "appversionname": "403101550",
            "gl_app_version": "4.3.1",
            "gl_app_build": "403101550",
            "x-ca-version": "1"
        ]
    }

    /// auth.py _gric_headers（get/token、车辆列表、行程共用）。
    private static func gricHeaders(deviceId: String) -> [String: String] {
        [
            "accept-language": "zh_CN",
            "x-api-signature-nonce": UUID().uuidString.lowercased(),
            "x-api-signature-version": "2.1",
            "x-app-id": appId,
            "x-app-version": "4.2.6",
            "x-device-brand": "google",
            "x-device-model": "sdk_gphone64_arm64",
            "x-device-os-version": "Android 13 (API 33)",
            "x-device-id": deviceId,
            "x-platform": "Android",
            "x-sales-platform": "LYNKCO",
            "x-tenant-id": "LYNKCO",
            "x-timestamp": String(Int(Date().timeIntervalSince1970 * 1000)),
            "x-tsp-platform": "2",
            "x-vehicle-brand": "LYNKCO"
        ]
    }

    /// auth.py _gric_sign：accept-language、authorization、排序的 x-* 头，
    /// body 非空时加 base64(MD5(body)) 行，最后 method 与 path。
    private func gricSign(method: String, path: String,
                          headers: [String: String], body: String,
                          signKey: String) -> String {
        var lines: [String] = []
        for name in ["accept-language", "authorization"] {
            if let value = headers[name], !value.isEmpty {
                lines.append("\(name):\(value)")
            }
        }
        for key in headers.keys.sorted()
        where key.hasPrefix("x-") && key != "x-signature" && !(headers[key] ?? "").isEmpty {
            lines.append("\(key):\(headers[key]!)")
        }
        if !body.isEmpty {
            lines.append(Data(Insecure.MD5.hash(data: Data(body.utf8))).base64EncodedString())
        }
        lines.append(method.uppercased())
        lines.append(path)
        return Self.hmacBase64(key: signKey, message: lines.joined(separator: "\n"))
    }

    private static func hmacBase64(key: String, message: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(
            for: Data(message.utf8),
            using: SymmetricKey(data: Data(key.utf8)))
        return Data(mac).base64EncodedString()
    }

    /// x-vehicle-identifier = base64(AES-128-CBC(key, iv, PKCS7, VIN))。
    /// key/iv 为算法常量（auth.py VEH_AES_KEY / VEH_AES_IV）。
    private static func vehicleIdentifier(vin: String) -> String {
        let key = Array("2cd8bafdd1c4789a".utf8)
        let iv = Array("765a61ce8a29a2e1".utf8)
        let input = Array(vin.utf8)
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        var moved = 0
        let status = CCCrypt(
            CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionPKCS7Padding),
            key, key.count, iv,
            input, input.count,
            &output, output.count, &moved)
        guard status == CCCryptorStatus(kCCSuccess) else { return "" }
        return Data(output.prefix(moved)).base64EncodedString()
    }

    // MARK: - HTTP 基础

    private func makeRequest(base: String, path: String,
                             params: [String: String], method: String) -> URLRequest {
        var urlString = base + path
        if !params.isEmpty {
            let query = params.keys.sorted()
                .map { "\($0)=\(Self.percentEncode(params[$0]!))" }
                .joined(separator: "&")
            urlString += "?" + query
        }
        var request = URLRequest(url: URL(string: urlString)!)
        request.httpMethod = method
        request.timeoutInterval = 25
        return request
    }

    private func perform(_ request: URLRequest) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw LynkAPIError.http(status, String(data: data.prefix(200), encoding: .utf8) ?? "非 JSON 返回")
        }
        if status != 200, json["code"] == nil {
            throw LynkAPIError.http(status, Self.shortDescription(json))
        }
        return json
    }

    private func checkOAuthCode(_ json: [String: Any], action: String) throws {
        guard Self.stringValue(json["code"]) == "success" else {
            throw LynkAPIError.api("\(action)失败：\(Self.stringValue(json["message"]) ?? Self.shortDescription(json))")
        }
    }

    private static func percentEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func shortDescription(_ json: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let text = String(data: data.prefix(200), encoding: .utf8) else { return "" }
        return text
    }

    // MARK: - JWT

    private static func jwtClaims(_ jwt: String) -> [String: Any] {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return [:] }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return [:]
        }
        return json
    }

    private static func jwtExpiry(_ jwt: String) -> TimeInterval {
        doubleValue(jwtClaims(jwt)["exp"]) ?? 0
    }

    // MARK: - 车况字段映射（const.py SENSORS / BINARY_SENSORS）

    private static func parseStatus(_ data: [String: Any]) -> VehicleStatus {
        let basic = data["basic"] as? [String: Any] ?? [:]
        let running = data["runningStatus"] as? [String: Any] ?? [:]
        let safety = data["drivingSafetyStatus"] as? [String: Any] ?? [:]
        let climate = data["climateStatus"] as? [String: Any] ?? [:]
        let maintenance = data["additionalMaintenanceStatus"] as? [String: Any] ?? [:]
        let position = basic["position"] as? [String: Any] ?? [:]

        var status = VehicleStatus()
        status.fuelLiters = number(running["fuelLevel"])
        status.fuelPercent = number(running["fuelLevelPct"])
        status.rangeKm = intValue(basic["distanceToEmpty"])
        status.odometerKm = intValue(maintenance["odometer"])
        status.tripMeter1Km = number(running["tripMeter1"]).map { $0 * 0.1 }
        status.tripMeter2Km = number(running["tripMeter2"]).map { $0 * 0.1 }
        status.coolantTempC = intValue(running["engineCoolantTemperature"])
        status.speedKmh = intValue(basic["speed"])
        // engineStatus 0 = 运行、1 = 熄火（编码与直觉相反）
        status.engineRunning = number(basic["engineStatus"]).map { $0 == 0 }
        status.batteryVoltage = number(maintenance["voltage"])
        status.maintenanceKmLeft = intValue(maintenance["distanceToService"])
        status.maintenanceDaysLeft = intValue(maintenance["daysToService"])
        status.avgFuelConsumption = number(running["aveFuelConsumption"])
        status.latitude = number(position["latitude"])
        status.longitude = number(position["longitude"])
        status.doorsLocked = flag(safety["centralLockingStatus"])
        status.doorOpen = ["doorOpenStatusDriver", "doorOpenStatusPassenger",
                           "doorOpenStatusDriverRear", "doorOpenStatusPassengerRear"]
            .map { flag(safety[$0]) ?? false }
        status.doorLocked = ["doorLockStatusDriver", "doorLockStatusPassenger",
                             "doorLockStatusDriverRear", "doorLockStatusPassengerRear"]
            .map { flag(safety[$0]) ?? false }
        status.trunkOpen = flag(safety["trunkOpenStatus"])
        status.hoodOpen = flag(safety["engineHoodOpenStatus"])
        // 后备箱锁极性相反：0 = 已锁
        status.trunkLocked = number(safety["trunkLockStatus"]).map { $0 == 0 }
        status.windowOpen = ["winPosDriver", "winPosPassenger",
                             "winPosDriverRear", "winPosPassengerRear"]
            .map { flag(climate[$0]) ?? false }
        status.sunroofOpen = flag(climate["sunroofPos"])
        status.parkingBrakeOn = flag(safety["electricParkBrakeStatus"])
        status.tireWarning = ["tyrePreWarningDriver", "tyrePreWarningPassenger",
                              "tyrePreWarningDriverRear", "tyrePreWarningPassengerRear"]
            .map { flag(maintenance[$0]) ?? false }
        status.remoteClimateOn = flag(climate["preClimateActive"])
        status.updatedAt = dateValue(data["updateTime"])
        if status.engineRunning != true, let parkTime = dateValue(basic["parkTime"]) {
            status.parkedMinutes = max(0, Int(Date().timeIntervalSince(parkTime) / 60))
        }
        return status
    }

    /// 数值字段：兼容 Int/Double/String；65535（0xFFFF 休眠哨兵）按无效处理。
    private static func number(_ value: Any?) -> Double? {
        let result = doubleValue(value)
        guard let result, result != 65535 else { return nil }
        return result
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber: return number.doubleValue
        case let string as String: return Double(string)
        default: return nil
        }
    }

    private static func intValue(_ value: Any?) -> Int? {
        number(value).map { Int($0.rounded()) }
    }

    /// 二进制字段：数值 != 0 为触发；字符串 "true"/"1"/"on" 为触发。
    private static func flag(_ value: Any?) -> Bool? {
        if let number = number(value) { return number != 0 }
        if let string = value as? String {
            return ["true", "1", "on"].contains(string.lowercased())
        }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        switch value {
        case let string as String: return string
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }

    /// 秒或毫秒时间戳 → Date。
    private static func dateValue(_ value: Any?) -> Date? {
        guard var ts = doubleValue(value), ts > 0 else { return nil }
        if ts > 1e12 { ts /= 1000 }
        return Date(timeIntervalSince1970: ts)
    }
}
