import Foundation

/// 领克云端客户端（只读阶段）。
///
/// 已核实（公开资料）：
/// - 登录：POST https://app-services.lynkco.com.cn/auth/login/mobileCodeLogin
///   手机号 + 短信验证码，URL 带 deviceId 查询参数，请求头 gl_dev_id 同值；
///   响应 data.centerTokenDto 含 token（约10分钟）、refreshToken（bearer<uuid>，约28天，只下发一次）。
/// - 续期：/auth/login/refresh，CA 签名（x-ca-*），refreshToken 会轮换，必须写回。
/// - 网关签名：阿里云 X-Ca HMAC-SHA256，见 XCaSigner。
///
/// 未公开、待实测确认（不要按猜测写死）：
/// - 短信验证码发送端点与 mobileCodeLogin 请求体字段名；
/// - 登录后换取 JWT 的换码端点；
/// - 车辆列表 / 车况状态端点（域名、路径、参数、token 头）；
/// - 车辆接口签名算法（只知密钥为 32 位十六进制）；
/// - 车况原始字段名（除 tripMeter1/2 外）。
/// 补齐方式：在车主自己设备上抓包分析官方 App，凭据只留本机。
enum LynkAPIError: LocalizedError {
    case notConfigured
    case endpointNotConfirmed(String)
    case http(Int, String)
    case decoding

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "还没填登录凭据，先到设置页填写。"
        case .endpointNotConfirmed(let what):
            return "\(what)接口尚未确认，待实测抓包后接通。"
        case .http(let code, let body):
            return "请求失败（\(code)）：\(body)"
        case .decoding:
            return "返回数据解析失败。"
        }
    }
}

struct LynkAPIClient {
    var credentials: LynkCredentials

    static let loginHost = "app-services.lynkco.com.cn"

    /// 发送短信验证码：端点未公开确认，确认后在此实现。
    func sendSMSCode(phone: String) async throws {
        throw LynkAPIError.endpointNotConfirmed("短信验证码发送")
    }

    /// 手机号 + 验证码登录：端点已确认，请求体字段名待确认。
    func login(phone: String, code: String) async throws -> LynkCredentials {
        throw LynkAPIError.endpointNotConfirmed("短信登录请求体")
    }

    /// 拉取车况：端点与车辆签名算法待确认。
    func fetchVehicleStatus() async throws -> VehicleStatus {
        guard credentials.isConfigured else { throw LynkAPIError.notConfigured }
        throw LynkAPIError.endpointNotConfirmed("车况读取")
    }
}
