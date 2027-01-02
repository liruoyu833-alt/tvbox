import Foundation
import Combine
import Network
import Security
import UIKit

// MARK: - iOS 内置 ADB 客户端（clean-room 实现，控制领克 OSN 车机无线 ADB）
// 协议：TCP 5555，24 字节帧头（command/arg0/arg1/length/checksum/magic，小端）
// CNXN 握手 → AUTH token RSA 签名 → 未知密钥时发公钥等车机屏幕授权 → OPEN/OKAY/WRTE/CLSE 流
// RSA 私钥只生成并保存在 iPhone Keychain，不导出、不进日志。

enum ADBError: LocalizedError {
    case message(String)
    case timeout(String)
    case invalidAddress(String)
    case portClosed(String)      // 连接被拒：目标可达但 5555 没人监听
    case connectTimeout(String)  // 超时无响应：地址不可达或被防火墙丢弃
    case authRejected(String)
    case disconnected(String)
    case notConnected
    var errorDescription: String? {
        switch self {
        case .message(let s), .timeout(let s), .invalidAddress(let s),
             .portClosed(let s), .connectTimeout(let s),
             .authRejected(let s), .disconnected(let s):
            return s
        case .notConnected:
            return "还没连接车机"
        }
    }
}

/// 连接状态：明确区分地址非法 / 连接被拒 / 超时无响应 / 等待授权 / 授权被拒 / 已连接，
/// 不把车机本机 ADB 已连接当手机端已验证
enum CarConnState: Equatable {
    case disconnected
    case connecting
    case waitingAuth
    case connected
    case invalidAddress
    case portClosed
    case timeout
    case authRejected
    case failed(String)

    var label: String {
        switch self {
        case .disconnected: return "未连接"
        case .connecting: return "连接中…"
        case .waitingAuth: return "等待车机授权"
        case .connected: return "已连接"
        case .invalidAddress: return "地址不对"
        case .portClosed: return "连接被拒"
        case .timeout: return "连接超时"
        case .authRejected: return "授权被拒"
        case .failed: return "连接失败"
        }
    }
    var isConnected: Bool { self == .connected }
}

struct FoundCar: Identifiable, Equatable {
    var id: String { ip }
    let ip: String
}

struct CarApp: Identifiable, Equatable {
    var id: String { package }
    let package: String
    let isSystem: Bool
    var name: String = ""          // 真实 label / 缓存名 / 内置对照名，空则显示包名
    var nameIsBuiltin: Bool = false // true = 内置对照表兜底，不是车机读回的真实名
    var apkPath: String = ""
    var versionName: String = ""   // dumpsys 读回，异步补齐
    var versionCode: String = ""
    var versionText: String {
        if versionName.isEmpty && versionCode.isEmpty { return "" }
        if versionCode.isEmpty { return "v\(versionName)" }
        if versionName.isEmpty { return "(\(versionCode))" }
        return "v\(versionName) (\(versionCode))"
    }
    var displayName: String { name.isEmpty ? package : name }
    var categoryText: String { isSystem ? "系统应用" : "第三方应用" }
}

/// 车机端镜像接收端（AirPlay/CarPlay），ADB 本身不能镜像 iPhone 画面。
/// v1.5.7 起只做底部可选检测说明，不再提供拉起入口（整屏镜像走自研桥接）。
struct MirrorReceiver: Identifiable, Equatable {
    var id: String { package }
    let name: String
    let package: String
}

/// ADB 命令页一次执行的结果：输出 + exit code + 是否超时，超时不假装成功
struct ADBCommandResult {
    let output: String
    let exitCode: Int?
    let timedOut: Bool
    let duration: TimeInterval
}

enum CarLinkMode: String, CaseIterable, Identifiable {
    case bridge, browser, player
    var id: String { rawValue }
    var title: String {
        switch self {
        case .bridge: return "桥接全屏"
        case .browser: return "浏览器"
        case .player: return "其他播放器"
        }
    }
}

// MARK: - ADB RSA 密钥（Keychain）

enum ADBKey {
    private static let tag = Data("com.zhi.xiaozhitv.adbkey".utf8)

    static func privateKey() throws -> SecKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag,
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecReturnRef as String: true
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let key = item {
            return key as! SecKey
        }
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tag
            ]
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attrs as CFDictionary, &error) else {
            // 并发/重复生成时再查一次
            var item2: CFTypeRef?
            if SecItemCopyMatching(query as CFDictionary, &item2) == errSecSuccess, let k2 = item2 {
                return k2 as! SecKey
            }
            throw ADBError.message("生成 ADB 密钥失败：\(error?.takeRetainedValue().localizedDescription ?? "未知错误")")
        }
        return key
    }

    /// AUTH token 是 20 字节，按 SHA1 摘要做 PKCS#1 v1.5 签名（ADB 协议约定）
    static func sign(token: Data) throws -> Data {
        let key = try privateKey()
        var error: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(key, .rsaSignatureDigestPKCS1v15SHA1,
                                              token as CFData, &error) else {
            throw ADBError.message("ADB 签名失败：\(error?.takeRetainedValue().localizedDescription ?? "未知错误")")
        }
        return sig as Data
    }

    /// adb 公钥格式：base64(RSAPublicKey 结构) + " 注释\0"
    /// 结构：len(u32) n0inv(u32) modulus[256]小端 rr[256]小端 exponent(i32)，均为小端
    static func publicKeyPayload() throws -> Data {
        let key = try privateKey()
        guard let pub = SecKeyCopyPublicKey(key) else {
            throw ADBError.message("取 ADB 公钥失败")
        }
        var error: Unmanaged<CFError>?
        guard let der = SecKeyCopyExternalRepresentation(pub, &error) as Data? else {
            throw ADBError.message("导出 ADB 公钥失败：\(error?.takeRetainedValue().localizedDescription ?? "未知错误")")
        }
        let (modulus, exponent) = try parseRSAPublicKeyDER(der)
        guard modulus.count == 256 else {
            throw ADBError.message("ADB 公钥模长异常（\(modulus.count) 字节）")
        }
        let modLE = [UInt8](modulus.reversed())
        var words = [UInt32](repeating: 0, count: 64)
        for i in 0..<64 {
            words[i] = UInt32(modLE[i * 4]) | UInt32(modLE[i * 4 + 1]) << 8
                | UInt32(modLE[i * 4 + 2]) << 16 | UInt32(modLE[i * 4 + 3]) << 24
        }
        // n0inv = -(modulus^-1 mod 2^32) mod 2^32，牛顿迭代
        var inv: UInt32 = 1
        for _ in 0..<5 { inv = inv &* (2 &- words[0] &* inv) }
        let n0inv = 0 &- inv
        let rr = rrModN(modulusWords: words)
        var out = Data()
        appendLE32(&out, 64)
        appendLE32(&out, n0inv)
        out.append(contentsOf: modLE)
        for w in rr { appendLE32(&out, w) }
        appendLE32(&out, UInt32(bitPattern: Int32(exponent)))
        let b64 = out.base64EncodedString()
        return Data("\(b64) xiaozhi@iphone\0".utf8)
    }

    private static func appendLE32(_ d: inout Data, _ v: UInt32) {
        d.append(UInt8(v & 0xff)); d.append(UInt8((v >> 8) & 0xff))
        d.append(UInt8((v >> 16) & 0xff)); d.append(UInt8((v >> 24) & 0xff))
    }

    /// rr = R^2 mod n，R = 2^2048，即 2^4096 mod n；逐位倍增取模
    private static func rrModN(modulusWords n: [UInt32]) -> [UInt32] {
        var v = [UInt32](repeating: 0, count: 64)
        v[0] = 1
        for _ in 0..<4096 {
            var carry: UInt32 = 0
            for i in 0..<64 {
                let newCarry = v[i] >> 31
                v[i] = (v[i] << 1) | carry
                carry = newCarry
            }
            if carry != 0 || !lessThan(v, n) {
                subtract(&v, n)
            }
        }
        return v
    }
    private static func lessThan(_ a: [UInt32], _ b: [UInt32]) -> Bool {
        for i in stride(from: 63, through: 0, by: -1) {
            if a[i] != b[i] { return a[i] < b[i] }
        }
        return false
    }
    private static func subtract(_ a: inout [UInt32], _ b: [UInt32]) {
        var borrow: Int64 = 0
        for i in 0..<64 {
            let d = Int64(a[i]) - Int64(b[i]) - borrow
            if d < 0 { a[i] = UInt32(d + (1 << 32)); borrow = 1 }
            else { a[i] = UInt32(d); borrow = 0 }
        }
    }

    /// 解析 PKCS#1 RSAPublicKey DER：SEQUENCE { INTEGER modulus, INTEGER exponent }
    private static func parseRSAPublicKeyDER(_ der: Data) throws -> (Data, Int) {
        let b = [UInt8](der)
        var pos = 0
        func readLen() throws -> Int {
            guard pos < b.count else { throw ADBError.message("公钥 DER 截断") }
            let first = Int(b[pos]); pos += 1
            if first < 0x80 { return first }
            let n = first & 0x7f
            guard n > 0, n <= 4, pos + n <= b.count else { throw ADBError.message("公钥 DER 长度异常") }
            var v = 0
            for _ in 0..<n { v = (v << 8) | Int(b[pos]); pos += 1 }
            return v
        }
        func readInt() throws -> [UInt8] {
            guard pos < b.count, b[pos] == 0x02 else { throw ADBError.message("公钥 DER 不是整数") }
            pos += 1
            let len = try readLen()
            guard pos + len <= b.count else { throw ADBError.message("公钥 DER 截断") }
            let v = Array(b[pos..<(pos + len)]); pos += len
            return v
        }
        guard b.count > 2, b[0] == 0x30 else { throw ADBError.message("公钥 DER 格式异常") }
        pos = 1
        _ = try readLen()
        var modulus = try readInt()
        while modulus.count > 1, modulus.first == 0 { modulus.removeFirst() }
        let expBytes = try readInt()
        var exponent = 0
        for x in expBytes { exponent = (exponent << 8) | Int(x) }
        return (Data(modulus), exponent)
    }
}

// MARK: - ADB 帧与流

private enum ADBCmd {
    static let cnxn: UInt32 = 0x4e584e43  // "CNXN"
    static let auth: UInt32 = 0x48545541  // "AUTH"
    static let open: UInt32 = 0x4e45504f  // "OPEN"
    static let okay: UInt32 = 0x59414b4f  // "OKAY"
    static let clse: UInt32 = 0x45534c43  // "CLSE"
    static let wrte: UInt32 = 0x45545257  // "WRTE"
}

/// CNXN 握手策略：一次点连接内按 A→B→C 依次试，收到 AUTH/CNXN 立即锁定不再切换。
/// 领克 OSN Android 9 改版 adbd 在新版 version/空 banner 下可能直接关闭连接（实测约 3 秒、未收到 AUTH），
/// 故先试 dadb 式 legacy version + 1MiB + features 分号 banner，再试当前写法，最后试 legacy 小包。
private struct HandshakeStrategy {
    let name: String
    let version: UInt32
    let maxData: UInt32
    let banner: String
    var versionText: String { String(format: "0x%08x", version) }
    var bannerText: String { banner.replacingOccurrences(of: "\0", with: "\\0") }
    static let ordered: [HandshakeStrategy] = [
        // dadb 式（甲壳虫类客户端常用库，已实测能连通该车机 adbd）：
        // legacy version、1MiB maxdata、features 后带分号再 NUL，旧 Android 对分号敏感
        HandshakeStrategy(
            name: "A dadb-legacy-features",
            version: 0x0100_0000,
            maxData: 1024 * 1024,
            banner: "host::features=shell_v2,cmd,stat_v2,ls_v2,fixed_push_mkdir,abb,abb_exec,remount_shell,sendrecv_v2;\0"),
        HandshakeStrategy(
            name: "B current",
            version: 0x0100_0001,
            maxData: 256 * 1024,
            banner: "host::\0"),
        HandshakeStrategy(
            name: "C legacy-small",
            version: 0x0100_0000,
            maxData: 4096,
            banner: "host::\0")
    ]
}

/// 单次握手尝试失败：retryable=true 表示还没收到 AUTH/CNXN，可自动换下一种策略
private struct HandshakeAttemptFailure: Error {
    let error: Error
    let retryable: Bool
    let summary: String        // 详细诊断，进日志
    let shortSummary: String   // 一行短汇总，进失败卡
    var abortCode: Int? = nil  // NWError 53/54/57 等连接中断类：整套握手自动重试
}

private final class ADBStream {
    let localId: UInt32
    var remoteId: UInt32 = 0
    var opened = false
    var closed = false
    var openFailed = false
    var buffer = Data()
    var okayCount = 0          // 收到 OKAY 次数（流控：发一块等一次 OKAY）
    var sentCount = 0
    init(localId: UInt32) { self.localId = localId }
}

// MARK: - 车机模型

final class CarModel: ObservableObject {
    @Published var state: CarConnState = .disconnected
    @Published var status = ""
    @Published var diag: [String] = []
    @Published var carIP = ""
    @Published var phoneIP = ""
    @Published var connectWarning = ""
    @Published var scanning = false
    @Published var found: [FoundCar] = []
    @Published var model = ""
    @Published var androidVersion = ""
    @Published var sdkVersion = ""
    @Published var resolution = ""
    @Published var density = ""
    @Published var storageText = ""
    @Published var batteryText = ""
    @Published var screenW = 1920
    @Published var screenH = 1080
    @Published var apps: [CarApp] = []
    @Published var appsLoading = false
    @Published var appsNameStatus = ""   // 应用名异步补齐进度，空 = 没在补
    @Published var busy = false
    @Published var installProgress: Double = 0
    @Published var installStatus = ""
    @Published var screenshotData: Data?
    @Published var screenshotTick = 0
    @Published var previewData: Data?
    @Published var previewBusy = false
    @Published var mirrorReceivers: [MirrorReceiver] = []
    @Published var mirrorChecked = false
    @Published var mirrorChecking = false
    // 自研桥接（com.zhi.bridge）：nil=还没检测，true/false=已装/未装
    @Published var bridgeInstalled: Bool?
    @Published var bridgeChecking = false
    @Published var bridgeBusy = false
    @Published var bridgeStatus = ""
    @Published var castHistory: [String] = []

    var connected: Bool { state.isConnected }
    var lastIP: String { UserDefaults.standard.string(forKey: "carLastIP") ?? "" }

    private let q = DispatchQueue(label: "adb.car")
    private var conn: NWConnection?
    private var recvBuffer = Data()
    private var streams: [UInt32: ADBStream] = [:]
    private var nextLocalId: UInt32 = 1
    private var serverMaxPayload = 4096
    private var handshakeDone = false
    private var handshakeError: Error?
    private var sentSignature = false
    private var sentPublicKey = false
    private var connectingIP = ""
    private var generation = 0   // 连接代次，旧连接回调不干扰新连接
    // 握手尝试诊断（均在 q 上读写）：策略锁定后不再自动换策略
    private var handshakeLocked = false       // 已收到 AUTH 或 CNXN
    private var lockedStrategyName = ""
    private var connectCancelled = false
    private var attemptStrategyName = ""
    private var attemptStartedAt: Date?
    private var attemptTCPReadyAt: Date?
    private var attemptCNXNSentAt: Date?
    private var attemptLockedAt: Date?
    private var attemptPublicKeySentAt: Date?
    private var attemptReceivedBytes = 0
    private var attemptFrameCount = 0
    private var attemptFirstFrame = ""
    private var attemptLastHeaderHex = ""
    private var attemptWaitingLogged = false
    private var attemptPathDesc = ""            // 最近一次 currentPath 描述（接口/本地/远端）
    private var attemptPathIsWiFi: Bool?        // 路径是否走 WiFi，nil=还没拿到
    private var attemptWaitingAt: Date?         // 进入 waiting 的时刻（强制 WiFi 后无 WiFi 会 waiting）
    private var attemptWaitingError = ""
    private var attemptAbortCode: Int?          // 本次尝试遇到的连接中断类 NWError 码（53/54/57/32）
    // 前后台重连（v1.5.6）：iOS 后台会杀 socket，进后台主动清理、回前台自动重连
    private var userDisconnected = false        // 用户主动断开：回前台不自动重连
    private var wasConnectedBeforeBackground = false
    private var backgroundReconnectIP = ""
    private var foregroundReconnectToken = 0    // 防重复触发回前台重连

    private let opLock = NSLock()
    private var opChain: Task<Void, Never> = Task {}

    init() {
        // 旧版可能存了带 :5555 的写法，读出来先规范化再回填/保存
        if let normalized = Self.normalizeIPv4(lastIP) {
            carIP = normalized
            if normalized != lastIP {
                UserDefaults.standard.set(normalized, forKey: "carLastIP")
            }
        }
        phoneIP = localWiFiIP() ?? ""
        castHistory = UserDefaults.standard.stringArray(forKey: "carCastHistory") ?? []
    }

    /// 手机当前 WiFi 网段（/24），拿不到返回空
    var phoneSubnet: String {
        guard let base = Self.subnetBase(phoneIP) else { return "" }
        return "\(base).0/24"
    }

    func refreshPhoneIP() {
        let ip = localWiFiIP() ?? ""
        DispatchQueue.main.async { self.phoneIP = ip }
    }

    // MARK: IP 规范化与网段诊断

    /// 接受 192.168.1.30、192.168.1.30:5555、带空格/全角冒号/全角数字等写法，
    /// 自动剥离端口并返回规范 IPv4；非法返回 nil（不误报端口未开放）
    static func normalizeIPv4(_ raw: String) -> String? {
        var s = raw
        // 全角数字/点/冒号/空格转半角
        let fullwidth: [(String, String)] = [
            ("０", "0"), ("１", "1"), ("２", "2"), ("３", "3"), ("４", "4"),
            ("５", "5"), ("６", "6"), ("７", "7"), ("８", "8"), ("９", "9"),
            ("．", "."), ("。", "."), ("：", ":"), ("　", " ")
        ]
        for (from, to) in fullwidth {
            s = s.replacingOccurrences(of: from, with: to)
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // 容忍粘贴成 "adb connect 192.168.1.30:5555" 或带协议头
        for prefix in ["adb connect ", "http://", "https://"] {
            if s.lowercased().hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        // 去掉路径尾巴与方括号
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        // 剥离端口：只认最后一个冒号后的纯数字段
        if let colon = s.lastIndex(of: ":") {
            let portPart = String(s[s.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)
            guard !portPart.isEmpty, portPart.allSatisfy({ $0.isNumber }) else {
                return nil
            }
            s = String(s[..<colon]).trimmingCharacters(in: .whitespaces)
        }
        // 段内空格去掉（如 192.168. 1 .30）
        s = s.replacingOccurrences(of: " ", with: "")
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var nums: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 3,
                  part.allSatisfy({ $0.isNumber }),
                  let v = Int(part), (0...255).contains(v) else { return nil }
            nums.append(v)
        }
        guard nums != [0, 0, 0, 0], nums != [255, 255, 255, 255] else { return nil }
        return nums.map { String($0) }.joined(separator: ".")
    }

    private static func octets(_ ip: String) -> [Int]? {
        guard let normalized = normalizeIPv4(ip) else { return nil }
        return normalized.split(separator: ".").compactMap { Int($0) }
    }

    static func subnetBase(_ ip: String) -> String? {
        guard let o = octets(ip) else { return nil }
        return "\(o[0]).\(o[1]).\(o[2])"
    }

    private static func isPrivateLAN(_ o: [Int]) -> Bool {
        if o[0] == 10 { return true }
        if o[0] == 172, (16...31).contains(o[1]) { return true }
        if o[0] == 192, o[1] == 168 { return true }
        return false
    }

    /// 连接前诊断警告（不硬拦截）：回环/链路本地/跨网段明说；198.18.x.x 是领克固定 ADB 地址不警告
    static func targetWarning(target: String, phoneIP: String) -> String? {
        guard let o = octets(target) else { return nil }
        let phoneDesc = phoneIP.isEmpty ? "手机 WiFi IP 没拿到"
            : "手机 \(phoneIP)（\(subnetBase(phoneIP) ?? "?").0/24）"
        if o[0] == 198, o[1] == 18 || o[1] == 19 {
            // 领克车机 ADB 固定内网地址（教程：连车机热点后填 198.18.34.15:5555，
            // 别的地址找不到车机），与手机网段不同是正常的，不警告
            return nil
        }
        if o[0] == 127 {
            return "\(target) 是回环地址（127.0.0.0/8），指的是设备自己，不是车机在局域网里的地址。\(phoneDesc)；请改填车机 WiFi 地址，或先点扫描。"
        }
        if o[0] == 169, o[1] == 254 {
            return "\(target) 是链路本地地址（169.254.0.0/16），通常是没拿到正常 DHCP 地址时自动生成的，手机多半连不上。\(phoneDesc)；确认车机已连上 WiFi 后改填它的 WiFi 地址，或先点扫描。"
        }
        if !isPrivateLAN(o) {
            return "\(target) 不是局域网私有地址，车机无线 ADB 只在同一局域网内可达。\(phoneDesc)；请改填车机 WiFi 的 192.168 / 172.20 / 10 开头地址，或先点扫描。"
        }
        if let phoneBase = subnetBase(phoneIP), let targetBase = subnetBase(target),
           phoneBase != targetBase {
            return "目标 \(target) 与\(phoneDesc)不在同一 /24 网段，可能不是同一 WiFi。若手机连的是车机热点，优先试领克固定地址 198.18.34.15（连接卡有快捷填入），热点网关如 192.168.15.1 超时不代表 ADB 没开；否则确认手机与车机连同一个 WiFi 后再连。仍可点连接尝试。"
        }
        if phoneIP.isEmpty {
            return "没拿到手机 WiFi IP，确认手机连着家里 WiFi 或开着热点、且已允许本地网络权限。目标 \(target)，仍可点连接尝试。"
        }
        return nil
    }

    // MARK: 日志/状态
    func log(_ s: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        let line = "[\(f.string(from: Date()))] \(s)"
        DispatchQueue.main.async {
            self.diag.append(line)
            if self.diag.count > 300 { self.diag.removeFirst(self.diag.count - 300) }
        }
    }
    func setStatus(_ s: String) {
        DispatchQueue.main.async { self.status = s }
        log(s)
    }
    private func setState(_ s: CarConnState) {
        DispatchQueue.main.async { self.state = s }
    }

    // MARK: 操作串行队列
    private func enqueue<T>(_ work: @escaping () async throws -> T) async throws -> T {
        opLock.lock()
        let prev = opChain
        let task = Task<T, Error> {
            _ = await prev.value
            return try await work()
        }
        opChain = Task { _ = try? await task.value }
        opLock.unlock()
        return try await task.value
    }
    /// 前台操作：串行执行，失败明确显示，不静默
    func perform(_ label: String, _ work: @escaping () async throws -> Void) {
        Task {
            do { try await enqueue(work) }
            catch {
                // 进后台/主动断开触发的取消不刷失败状态，避免盖掉回前台自动重连提示
                if error.localizedDescription.contains("已取消连接车机") {
                    log("\(label)已取消（进后台或主动断开）")
                } else {
                    setStatus("\(label)失败：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: 连接
    /// 返回规范化后的 IP 供输入框回填；非法返回 nil 并明确提示格式
    @discardableResult
    func connect(ip rawIP: String) -> String? {
        q.async { self.userDisconnected = false }
        refreshPhoneIP()
        guard let ip = Self.normalizeIPv4(rawIP) else {
            setState(.invalidAddress)
            DispatchQueue.main.async { self.connectWarning = "" }
            setStatus("车机地址格式不对：「\(rawIP.trimmingCharacters(in: .whitespacesAndNewlines))」。填车机 WiFi 的 IPv4 地址，如 192.168.1.30（带 :5555 也行，会自动去掉），或先扫描局域网")
            return nil
        }
        let warning = Self.targetWarning(target: ip, phoneIP: localWiFiIP() ?? "")
        DispatchQueue.main.async {
            self.carIP = ip
            self.connectWarning = warning ?? ""
        }
        if let warning { log("连接前诊断：\(warning)") }
        perform("连接车机") { [weak self] in
            guard let self else { return }
            try await self.connectInternal(ip: ip)
            await self.refreshInfoInternal()
        }
        return ip
    }

    func disconnect() {
        q.async { [weak self] in
            guard let self else { return }
            self.userDisconnected = true   // 主动断开：回前台不自动重连
            self.wasConnectedBeforeBackground = false
            self.foregroundReconnectToken += 1
            self.connectCancelled = true
            self.generation += 1
            self.conn?.cancel(); self.conn = nil
            self.streams.values.forEach { $0.closed = true }
            self.streams.removeAll()
            self.handshakeDone = false
            self.handshakeLocked = false
        }
        setState(.disconnected)
        setStatus("已断开车机连接")
    }

    private func connectInternal(ip rawIP: String, fixRotationOnConnect: Bool = true) async throws {
        guard let ip = Self.normalizeIPv4(rawIP) else {
            setState(.invalidAddress)
            throw ADBError.invalidAddress(
                "车机地址格式不对：「\(rawIP)」。填车机 WiFi 的 IPv4 地址，如 192.168.1.30")
        }
        if connected, carIP == ip { return }
        q.sync { connectCancelled = false }
        let myIP = localWiFiIP() ?? ""
        let warning = Self.targetWarning(target: ip, phoneIP: myIP)
        DispatchQueue.main.async {
            self.carIP = ip
            self.phoneIP = myIP
            self.connectWarning = warning ?? ""
        }
        log("ADB 连接 目标 \(ip):5555，手机 IP \(myIP.isEmpty ? "未知" : myIP)"
            + (Self.subnetBase(myIP).map { "，网段 \($0).0/24" } ?? ""))
        if let warning { log("连接前诊断：\(warning)") }
        // 预生成密钥，失败早暴露
        _ = try ADBKey.privateKey()

        // 一次点连接内依次试三种 CNXN 策略；收到 AUTH/CNXN 立即锁定，不再切换。
        // v1.5.3：连接强制走 WiFi 接口（目标 198.18.34.15 不在手机 WiFi 子网内，
        // 默认路由可能走蜂窝/默认路径致数据黑洞）；车机已永久开启 ADB，
        // 不把「未开启无线 ADB」当首要原因，结论以路径日志与每种策略结果为准。
        // v1.5.6：连接中断类错误（NWError 53/54/57，退后台后常见）整套握手自动重试
        // 最多 3 次、间隔 0.5/1/2 秒，每次都是全新连接对象；仍失败才报错（中文文案）。
        let retryDelays: [Double] = [0.5, 1.0, 2.0]
        var retryCount = 0
        while true {
            var results: [String] = []
            var abortFailure: HandshakeAttemptFailure?
            for (index, strategy) in HandshakeStrategy.ordered.enumerated() {
                if q.sync(execute: { connectCancelled }) {
                    setState(.disconnected)
                    throw ADBError.disconnected("已取消连接车机")
                }
                setState(.connecting)
                setStatus(retryCount > 0
                    ? "连接被系统中断，正在自动重试（第 \(retryCount)/\(retryDelays.count) 次），握手策略 \(strategy.name)…"
                    : "连接车机 \(ip):5555，握手策略 \(strategy.name)（\(index + 1)/\(HandshakeStrategy.ordered.count)）…")
                do {
                    try await connectAttempt(ip: ip, strategy: strategy)
                    let locked = q.sync { lockedStrategyName }
                    let pathTag = q.sync { attemptPathIsWiFi == true ? "，路径 wifi" : "" }
                    UserDefaults.standard.set(ip, forKey: "carLastIP")
                    DispatchQueue.main.async { self.connectWarning = "" }
                    setState(.connected)
                    // 把车机 IP 写进桥接共享配置，广播扩展启动时读它连 27183；
                    // App Group 未生效时写不进去，扩展退回默认固定地址（界面明说）
                    let bridgeQuality = UserDefaults.standard.object(
                        forKey: "bridgeQuality") as? Int ?? 1
                    let shared = BridgeShared.writeConfig(
                        .make(carIP: ip, quality: bridgeQuality))
                    log(shared
                        ? "桥接共享配置已写入：\(ip):\(BridgeShared.bridgePort)"
                        : "桥接共享配置写不进去（App Group 未生效），广播扩展将用默认 \(BridgeShared.defaultCarIP):\(BridgeShared.bridgePort)")
                    setStatus("已连接车机 \(ip)（ADB 授权通过，握手策略 \(locked.isEmpty ? strategy.name : locked)\(pathTag)）")
                    // 连接成功先转正一次：此前 monkey/投屏可能已把屏幕翻成 180°；
                    // 回前台自动重连不转正，避免打断车机正在播的链接视频
                    if fixRotationOnConnect {
                        _ = await fixRotationInternal(reason: "连接成功", ensure: false)
                    } else {
                        log("回前台重连：只恢复控制通道，不转正、不重投，不打断车机播放")
                    }
                    return
                } catch let failure as HandshakeAttemptFailure {
                    results.append(failure.shortSummary)
                    log("握手策略 \(strategy.name) 结果：\(failure.summary)")
                    if failure.abortCode != nil, !q.sync(execute: { connectCancelled }) {
                        // 连接被系统中断：换策略没用，整套握手稍后重试
                        abortFailure = failure
                        break
                    }
                    if !failure.retryable {
                        // 已收到 AUTH/CNXN 并锁定，或等待授权超时/被拒/无 WiFi 路径：不再换策略
                        let prior = results.dropLast().isEmpty ? ""
                            : "\n此前尝试：\n" + results.dropLast().joined(separator: "\n")
                        let message = "\(failure.error.localizedDescription)\(prior)"
                        if let adbError = failure.error as? ADBError,
                           case .authRejected = adbError {
                            setState(.authRejected)
                            throw ADBError.authRejected(message)
                        }
                        if q.sync(execute: { connectCancelled }) {
                            setState(.disconnected)
                            throw ADBError.disconnected("已取消连接车机")
                        }
                        setState(.failed(message))
                        throw ADBError.disconnected(message)
                    }
                    if index + 1 < HandshakeStrategy.ordered.count {
                        log("策略 \(strategy.name) 未收到 AUTH/CNXN，自动换下一种策略")
                    }
                }
            }
            if let abortFailure {
                if retryCount < retryDelays.count {
                    let delay = retryDelays[retryCount]
                    retryCount += 1
                    log("连接被系统中断（NWError \(abortFailure.abortCode ?? -1)），\(delay) 秒后自动重试整套握手（第 \(retryCount)/\(retryDelays.count) 次）")
                    setState(.connecting)
                    setStatus("连接被系统中断，正在自动重试（第 \(retryCount)/\(retryDelays.count) 次）…")
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    if q.sync(execute: { connectCancelled }) {
                        setState(.disconnected)
                        throw ADBError.disconnected("已取消连接车机")
                    }
                    continue
                }
                let message = "连接被系统中断（退后台后常见），已自动重试 \(retryCount) 次仍失败，确认手机还连着车机热点后点连接\n"
                    + results.joined(separator: "\n")
                setState(.failed(message))
                throw ADBError.disconnected(message)
            }
            let message = "三种握手都没收到 AUTH（已强制走 WiFi 接口）：\n"
                + results.joined(separator: "\n")
                + "\n确认 iPhone 已连车机热点、WiFi 图标在；详情在「我的 → 诊断日志」，可复制发来。"
            setState(.failed(message))
            throw ADBError.disconnected(message)
        }
    }

    /// 单次握手尝试：未收到 AUTH/CNXN 前被关闭/无响应可重试下一种策略；
    /// 已发公钥等待授权时给足 75 秒，不被策略超时误杀。
    private func connectAttempt(ip: String, strategy: HandshakeStrategy) async throws {
        let gen: Int = q.sync {
            generation += 1
            conn?.cancel(); conn = nil
            streams.values.forEach { $0.closed = true }
            streams.removeAll()
            recvBuffer.removeAll()
            handshakeDone = false
            handshakeError = nil
            handshakeLocked = false
            lockedStrategyName = ""
            sentSignature = false
            sentPublicKey = false
            connectingIP = ip
            attemptStrategyName = strategy.name
            attemptStartedAt = Date()
            attemptTCPReadyAt = nil
            attemptCNXNSentAt = nil
            attemptLockedAt = nil
            attemptPublicKeySentAt = nil
            attemptReceivedBytes = 0
            attemptFrameCount = 0
            attemptFirstFrame = ""
            attemptLastHeaderHex = ""
            attemptWaitingLogged = false
            attemptPathDesc = ""
            attemptPathIsWiFi = nil
            attemptWaitingAt = nil
            attemptWaitingError = ""
            attemptAbortCode = nil
            return generation
        }
        log("握手尝试 \(strategy.name)：version=\(strategy.versionText) maxdata=\(strategy.maxData) banner=\(strategy.bannerText)，强制 WiFi 接口、禁用蜂窝")

        let c = NWConnection(host: NWEndpoint.Host(ip),
                             port: NWEndpoint.Port(rawValue: 5555)!,
                             using: Self.tcpParameters())
        q.sync { conn = c }
        c.pathUpdateHandler = { [weak self] path in
            guard let self, self.generation == gen else { return }  // 回调在 q 上
            let desc = Self.pathDescription(path)
            if desc != self.attemptPathDesc {
                self.attemptPathDesc = desc
                self.attemptPathIsWiFi = path.usesInterfaceType(.wifi)
                self.log("策略 \(strategy.name)：路径更新 \(desc)")
            }
        }
        c.stateUpdateHandler = { [weak self] st in
            guard let self, self.generation == gen else { return }  // 回调在 q 上，不能 q.sync
            switch st {
            case .ready:
                let now = Date()
                self.attemptTCPReadyAt = now
                self.attemptCNXNSentAt = now
                let elapsed = self.attemptStartedAt.map { now.timeIntervalSince($0) } ?? 0
                self.logPathLocked(c, label: "策略 \(strategy.name) TCP ready 时路径")
                if self.attemptPathIsWiFi == false {
                    self.setStatus("警告：当前连接路径不是 WiFi（\(self.attemptPathDesc)），去车机热点的连接可能走错接口")
                }
                self.log("策略 \(strategy.name)：TCP ready（\(String(format: "%.1f", elapsed)) 秒），发 CNXN version=\(strategy.versionText) maxdata=\(strategy.maxData) banner=\(strategy.bannerText)")
                self.sendFrame(cmd: ADBCmd.cnxn, arg0: strategy.version, arg1: strategy.maxData,
                               payload: Data(strategy.banner.utf8))
                self.receiveLoop(c, gen: gen)
            case .waiting(let e):
                if let code = Self.abortCode(e) {
                    self.attemptAbortCode = code
                    self.log("策略 \(strategy.name)：连接被系统中断 NWError \(code)（原文进诊断：\(e.localizedDescription)）")
                    self.failHandshake(ADBError.disconnected(
                        "连接被系统中断（退后台后常见），正在自动重试…"))
                } else if self.isRefused(e) {
                    self.failHandshake(ADBError.portClosed(
                        "连接被拒：\(ip):5555 没人监听（策略 \(strategy.name)）"))
                } else {
                    if self.attemptWaitingAt == nil { self.attemptWaitingAt = Date() }
                    self.attemptWaitingError = e.localizedDescription
                    if !self.attemptWaitingLogged {
                        self.attemptWaitingLogged = true
                        self.logPathLocked(c, label: "策略 \(strategy.name) waiting 时路径")
                        self.log("策略 \(strategy.name)：连接等待中（已强制 WiFi）：\(e.localizedDescription)；确认 iPhone 已连车机热点、WiFi 图标在")
                    }
                }
            case .failed(let e):
                self.logPathLocked(c, label: "策略 \(strategy.name) 连接失败时路径")
                self.log("策略 \(strategy.name)：连接失败原文（诊断）：\(e.localizedDescription)")
                if let code = Self.abortCode(e) {
                    self.attemptAbortCode = code
                    self.failHandshake(ADBError.disconnected(
                        "连接被系统中断（退后台后常见），正在自动重试…"))
                } else if self.isRefused(e) {
                    self.failHandshake(ADBError.portClosed(
                        "连接被拒：\(ip):5555 没人监听（策略 \(strategy.name)）"))
                } else {
                    self.failHandshake(ADBError.disconnected(
                        "连接失败（策略 \(strategy.name)）：\(Self.localizedNWError(e))"))
                }
            case .cancelled:
                break
            default:
                break
            }
        }
        c.start(queue: q)

        while true {
            let snap = q.sync {
                (done: handshakeDone, err: handshakeError, locked: handshakeLocked,
                 waiting: sentPublicKey, cancelled: connectCancelled,
                 started: attemptStartedAt, cnxnSent: attemptCNXNSentAt,
                 lockedAt: attemptLockedAt, publicAt: attemptPublicKeySentAt,
                 pathWaitingAt: attemptWaitingAt, pathWaitingError: attemptWaitingError)
            }
            if snap.done { return }
            if snap.cancelled {
                q.async { c.cancel() }
                let summary = q.sync { self.attemptSummaryLocked(reason: "用户取消") }
                let short = q.sync { self.attemptShortSummaryLocked() }
                throw HandshakeAttemptFailure(
                    error: ADBError.disconnected("已取消连接车机"),
                    retryable: false, summary: summary, shortSummary: short)
            }
            if let err = snap.err {
                q.async { c.cancel() }
                let summary = q.sync { self.attemptSummaryLocked(reason: err.localizedDescription) }
                let short = q.sync { self.attemptShortSummaryLocked() }
                let abort = q.sync { self.attemptAbortCode }
                throw HandshakeAttemptFailure(
                    error: err,
                    retryable: abort != nil ? !snap.waiting : (!snap.locked && !snap.waiting),
                    summary: summary, shortSummary: short, abortCode: abort)
            }
            let now = Date()
            if snap.waiting {
                // 已发公钥等车机屏幕授权：给足 75 秒
                let base = snap.publicAt ?? snap.lockedAt ?? snap.started ?? now
                if now.timeIntervalSince(base) > 75 {
                    q.sync { generation += 1; conn = nil }
                    q.async { c.cancel() }
                    setState(.authRejected)
                    let summary = q.sync { self.attemptSummaryLocked(reason: "等待车机授权超时") }
                    let short = q.sync { self.attemptShortSummaryLocked() }
                    throw HandshakeAttemptFailure(
                        error: ADBError.authRejected(
                            "等待车机授权超时：车机屏幕没点允许，或授权弹窗没出现。重新连接再试，连接时盯着车机屏幕"),
                        retryable: false, summary: summary, shortSummary: short)
                }
            } else if snap.locked {
                // 已收到 AUTH 并锁定策略：等签名后续/公钥阶段，15 秒无后续判失败且不换策略
                let base = snap.lockedAt ?? snap.started ?? now
                if now.timeIntervalSince(base) > 15 {
                    q.sync { generation += 1; conn = nil }
                    q.async { c.cancel() }
                    let summary = q.sync { self.attemptSummaryLocked(reason: "收到 AUTH 后 15 秒无后续") }
                    let short = q.sync { self.attemptShortSummaryLocked() }
                    throw HandshakeAttemptFailure(
                        error: ADBError.disconnected(
                            "收到 AUTH 后车机 15 秒无后续（策略 \(strategy.name) 已锁定，不再换策略）"),
                        retryable: false, summary: summary, shortSummary: short)
                }
            } else if let cnxnSent = snap.cnxnSent {
                // CNXN 后约 4 秒还没 AUTH/CNXN：换下一种策略
                if now.timeIntervalSince(cnxnSent) > 4 {
                    q.sync { self.logPathLocked(c, label: "策略 \(strategy.name) CNXN 无响应时路径") }
                    let summary = q.sync { self.attemptSummaryLocked(reason: "CNXN 后 4 秒无响应，未收到 AUTH") }
                    let short = q.sync { self.attemptShortSummaryLocked() }
                    q.sync { generation += 1; conn = nil; handshakeDone = false }
                    q.async { c.cancel() }
                    throw HandshakeAttemptFailure(
                        error: ADBError.connectTimeout(
                            "CNXN 后 4 秒无响应，未收到 AUTH（策略 \(strategy.name)）"),
                        retryable: true, summary: summary, shortSummary: short)
                }
            } else if let pathWaitingAt = snap.pathWaitingAt,
                      now.timeIntervalSince(pathWaitingAt) > 4 {
                // 已强制 WiFi 仍 waiting 超过 4 秒：多半没连车机热点/WiFi 不可用，
                // 三种策略走同一接口，换策略没用，直接明说不重试
                q.sync { self.logPathLocked(c, label: "策略 \(strategy.name) waiting 超时时路径") }
                let summary = q.sync { self.attemptSummaryLocked(reason: "强制 WiFi 后连接 waiting 超过 4 秒：\(snap.pathWaitingError)") }
                let short = q.sync { self.attemptShortSummaryLocked(conclusion: "WiFi 路径等待超时") }
                q.sync { generation += 1; conn = nil; handshakeDone = false }
                q.async { c.cancel() }
                throw HandshakeAttemptFailure(
                    error: ADBError.connectTimeout(
                        "连接在等待 WiFi 路径（已强制走 WiFi、禁用蜂窝）：确认 iPhone 已连车机热点、WiFi 图标在，再点连接"),
                    retryable: false, summary: summary, shortSummary: short)
            } else if let started = snap.started, now.timeIntervalSince(started) > 6 {
                q.sync { self.logPathLocked(c, label: "策略 \(strategy.name) TCP 超时时路径") }
                let summary = q.sync { self.attemptSummaryLocked(reason: "TCP 6 秒未 ready") }
                let short = q.sync { self.attemptShortSummaryLocked() }
                q.sync { generation += 1; conn = nil; handshakeDone = false }
                q.async { c.cancel() }
                throw HandshakeAttemptFailure(
                    error: ADBError.connectTimeout(
                        "连接超时：\(ip):5555 无响应（策略 \(strategy.name)，已强制 WiFi，TCP 6 秒未 ready）；确认 iPhone 已连车机热点、WiFi 图标在"),
                    retryable: true, summary: summary, shortSummary: short)
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// 车机 ADB 的 TCP 参数：TCP_NODELAY + 强制 WiFi 接口、禁用蜂窝。
    /// 领克固定地址 198.18.34.15 不在手机 WiFi 子网（192.168.15.0/24）内，
    /// 默认路由可能把连接走蜂窝/默认路径（车机热点无外网）致数据黑洞；
    /// 甲壳虫在安卓上会绑 WiFi 网络，iOS 这边用 requiredInterfaceType 对齐。
    /// 只用于车机连接与扫描 probe，电视模式连接不走这里、不受影响。
    private static func tcpParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.requiredInterfaceType = .wifi
        params.prohibitedInterfaceTypes = [.cellular]
        return params
    }

    private static func interfaceTypeName(_ t: NWInterface.InterfaceType) -> String {
        switch t {
        case .wifi: return "wifi"
        case .cellular: return "cellular"
        case .wiredEthernet: return "wiredEthernet"
        case .loopback: return "loopback"
        case .other: return "other"
        @unknown default: return "other"
        }
    }

    private static func endpointText(_ e: NWEndpoint?) -> String {
        guard let e else { return "无" }
        switch e {
        case .hostPort(let host, let port): return "\(host):\(port.rawValue)"
        default: return "\(e)"
        }
    }

    /// 路径一行描述：接口类型（wifi/cellular/other）+ 本地/远端 endpoint + 状态
    private static func pathDescription(_ path: NWPath?) -> String {
        guard let path else { return "接口=未知（无 currentPath）" }
        let ifaces = path.availableInterfaces
            .map { "\(interfaceTypeName($0.type))(\($0.name))" }
            .joined(separator: ",")
        let status: String
        switch path.status {
        case .satisfied: status = "satisfied"
        case .unsatisfied: status = "unsatisfied"
        case .requiresConnection: status = "requiresConnection"
        @unknown default: status = "unknown"
        }
        return "接口=\(ifaces.isEmpty ? "无" : ifaces) 本地=\(endpointText(path.localEndpoint))"
            + " 远端=\(endpointText(path.remoteEndpoint)) 状态=\(status)"
            + (path.isExpensive ? " expensive" : "")
    }

    /// 记录当前路径一行并更新 attemptPathIsWiFi（必须在 q 上调用）
    private func logPathLocked(_ c: NWConnection?, label: String) {
        if let path = c?.currentPath {
            attemptPathDesc = Self.pathDescription(path)
            attemptPathIsWiFi = path.usesInterfaceType(.wifi)
            log("\(label)：\(attemptPathDesc)")
        } else {
            // 连接已取消时 currentPath 可能为空，保留最近一次已知路径不覆盖
            log("\(label)：\(attemptPathDesc.isEmpty ? "接口=未知（无 currentPath）" : attemptPathDesc + "（最近一次已知路径）")")
        }
    }

    private static func cmdName(_ cmd: UInt32) -> String {
        switch cmd {
        case ADBCmd.cnxn: return "CNXN"
        case ADBCmd.auth: return "AUTH"
        case ADBCmd.open: return "OPEN"
        case ADBCmd.okay: return "OKAY"
        case ADBCmd.clse: return "CLSE"
        case ADBCmd.wrte: return "WRTE"
        default: return "未知(0x\(String(cmd, radix: 16)))"
        }
    }

    private static func hexPrefix(_ data: Data, _ count: Int) -> String {
        data.prefix(count).map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    /// 当前尝试的一行诊断汇总（必须在 q 上调用）
    private func attemptSummaryLocked(reason: String) -> String {
        let base = attemptCNXNSentAt ?? attemptTCPReadyAt ?? attemptStartedAt
        let elapsed = base.map { Date().timeIntervalSince($0) } ?? 0
        let first = attemptFirstFrame.isEmpty ? "无" : attemptFirstFrame
        return "\(attemptStrategyName)：\(reason)，耗时 \(String(format: "%.1f", elapsed)) 秒，"
            + "收到 \(attemptReceivedBytes) 字节，首帧 \(first)，"
            + (handshakeLocked ? "已收到 AUTH/CNXN 并锁定" : "未收到 AUTH")
            + "，路径 \(attemptPathDesc.isEmpty ? "未知" : attemptPathDesc)"
    }

    /// 失败卡用的一行短汇总：策略名 + 耗时 + 收到字节 + 路径接口 + 结论（必须在 q 上调用）
    private func attemptShortSummaryLocked(conclusion: String? = nil) -> String {
        let base = attemptCNXNSentAt ?? attemptTCPReadyAt ?? attemptStartedAt
        let elapsed = base.map { Date().timeIntervalSince($0) } ?? 0
        let pathTag: String
        switch attemptPathIsWiFi {
        case .some(true): pathTag = "wifi"
        case .some(false): pathTag = "非wifi"
        case .none: pathTag = "路径未知"
        }
        let verdict = conclusion ?? (handshakeLocked ? "已收到 AUTH"
            : (attemptReceivedBytes == 0 ? "未收到 AUTH" : "首帧 \(attemptFirstFrame)"))
        return "\(attemptStrategyName) · \(String(format: "%.1f", elapsed))s · 收到\(attemptReceivedBytes)B · \(pathTag) · \(verdict)"
    }

    private func isRefused(_ e: NWError) -> Bool {
        if case .posix(let code) = e, code == .ECONNREFUSED { return true }
        return e.localizedDescription.contains("refused") || e.localizedDescription.contains("61")
    }

    /// 连接中断类 NWError（53 ECONNABORTED / 54 ECONNRESET / 57 ENOTCONN / 32 EPIPE）：
    /// iOS 退后台杀 socket 后最常见，归类为可重试，整套握手自动重试。
    private static func abortCode(_ e: NWError) -> Int? {
        if case .posix(let code) = e, [53, 54, 57, 32].contains(Int(code.rawValue)) {
            return Int(code.rawValue)
        }
        return nil
    }

    /// NWError 中文化（英文原文只进诊断日志，不直接甩给用户）
    private static func localizedNWError(_ e: NWError) -> String {
        if abortCode(e) != nil { return "连接被系统中断（退后台后常见）" }
        if case .posix(let code) = e {
            switch Int(code.rawValue) {
            case 60: return "连接超时，车机没响应"
            case 50: return "网络已断开，确认手机还连着车机热点"
            case 51, 65: return "车机地址不可达，确认手机还连着车机热点"
            case 61: return "连接被拒，车机 5555 没人监听"
            default: return "网络连接失败（错误码 \(code.rawValue)），确认手机还连着车机热点后重试"
            }
        }
        return "网络连接失败，确认手机还连着车机热点后重试"
    }

    private func failHandshake(_ error: Error) {
        q.async { [weak self] in
            guard let self, !self.handshakeDone, self.handshakeError == nil else { return }
            self.handshakeError = error
            if let adb = error as? ADBError {
                switch adb {
                case .invalidAddress: self.setState(.invalidAddress)
                case .portClosed: self.setState(.portClosed)
                case .connectTimeout: self.setState(.timeout)
                case .authRejected: self.setState(.authRejected)
                default: self.setState(self.attemptAbortCode != nil ? .connecting : .failed(error.localizedDescription))
                }
            }
            self.logPathLocked(self.conn, label: "策略 \(self.attemptStrategyName) 失败时路径")
            self.log("握手尝试失败：\(self.attemptSummaryLocked(reason: error.localizedDescription))")
        }
    }

    private func connectionLost(_ reason: String, abortCode: Int? = nil) {
        q.async { [weak self] in
            guard let self else { return }
            if let abortCode { self.attemptAbortCode = abortCode }
            let wasConnected = self.handshakeDone
            let wasWaiting = self.sentPublicKey && !self.handshakeDone
            let wasLocked = self.handshakeLocked && !self.handshakeDone
            let sentCNXN = self.attemptCNXNSentAt != nil
            self.streams.values.forEach { $0.closed = true }
            self.streams.removeAll()
            self.handshakeDone = false
            if wasWaiting {
                self.failHandshakeLocked(ADBError.authRejected(
                    "授权未通过：车机拒绝了授权或弹窗超时。重新连接，弹窗出现时在车机屏幕点允许。\(self.attemptShortSummaryLocked())"))
            } else if wasConnected {
                self.handshakeLocked = false
                self.setState(.disconnected)
                self.setStatus("车机连接已断开（\(reason)），点连接可重连")
            } else if self.handshakeError == nil {
                if wasLocked {
                    self.failHandshakeLocked(ADBError.disconnected(
                        "收到 AUTH 后连接被关闭（策略 \(self.attemptStrategyName) 已锁定，不再换策略）：\(self.attemptShortSummaryLocked())"))
                } else if abortCode != nil {
                    self.failHandshakeLocked(ADBError.disconnected(
                        "连接被系统中断（退后台后常见），正在自动重试…"))
                } else if sentCNXN {
                    self.failHandshakeLocked(ADBError.disconnected(
                        "CNXN 后被关闭（未收到 AUTH）：\(self.attemptShortSummaryLocked())"))
                } else {
                    self.failHandshakeLocked(ADBError.disconnected(
                        "TCP 连接在发 CNXN 前被关闭：\(self.attemptShortSummaryLocked())"))
                }
            }
        }
    }
    private func failHandshakeLocked(_ error: Error) {
        // 已在 q 上
        guard !handshakeDone, handshakeError == nil else { return }
        handshakeError = error
        if let adb = error as? ADBError {
            switch adb {
            case .invalidAddress: setState(.invalidAddress)
            case .portClosed: setState(.portClosed)
            case .connectTimeout: setState(.timeout)
            case .authRejected: setState(.authRejected)
            default: setState(attemptAbortCode != nil ? .connecting : .failed(error.localizedDescription))
            }
        }
        logPathLocked(conn, label: "策略 \(attemptStrategyName) 失败时路径")
        log("握手尝试失败：\(attemptSummaryLocked(reason: error.localizedDescription))")
    }

    // MARK: 帧收发
    private func sendFrame(cmd: UInt32, arg0: UInt32, arg1: UInt32, payload: Data) {
        var frame = Data()
        func le32(_ v: UInt32) {
            frame.append(UInt8(v & 0xff)); frame.append(UInt8((v >> 8) & 0xff))
            frame.append(UInt8((v >> 16) & 0xff)); frame.append(UInt8((v >> 24) & 0xff))
        }
        var checksum: UInt32 = 0
        for b in payload { checksum &+= UInt32(b) }
        le32(cmd); le32(arg0); le32(arg1); le32(UInt32(payload.count)); le32(checksum); le32(cmd ^ 0xffff_ffff)
        frame.append(payload)
        let cmdLabel = Self.cmdName(cmd)
        let payloadCount = payload.count
        q.async { [weak self] in
            guard let self, let conn = self.conn else {
                self?.log("发送 \(cmdLabel) 失败：连接已不存在（payload \(payloadCount) 字节）")
                return
            }
            conn.send(content: frame, completion: .contentProcessed { [weak self] error in
                if let error {
                    self?.log("发送 \(cmdLabel) 失败：\(error.localizedDescription)（payload \(payloadCount) 字节）")
                }
            })
        }
    }

    private func receiveLoop(_ c: NWConnection, gen: Int) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 262144) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            // 回调在 q 上
            guard self.generation == gen else { return }
            if let data, !data.isEmpty {
                self.attemptReceivedBytes += data.count
                self.recvBuffer.append(data)
                self.parseFrames()
            }
            if let error {
                self.log("接收出错原文（诊断）：\(error.localizedDescription)")
                self.connectionLost(Self.localizedNWError(error),
                                    abortCode: Self.abortCode(error))
                return
            }
            if isComplete {
                self.log("连接被车机关闭：\(self.attemptSummaryLocked(reason: "车机关闭了连接"))")
                self.connectionLost("车机关闭了连接")
                return
            }
            self.receiveLoop(c, gen: gen)
        }
    }

    private func parseFrames() {
        // 在 q 上调用
        while recvBuffer.count >= 24 {
            func u32(_ off: Int) -> UInt32 {
                let i = recvBuffer.startIndex + off
                return UInt32(recvBuffer[i]) | UInt32(recvBuffer[i + 1]) << 8
                    | UInt32(recvBuffer[i + 2]) << 16 | UInt32(recvBuffer[i + 3]) << 24
            }
            let header = recvBuffer.subdata(
                in: recvBuffer.startIndex..<(recvBuffer.startIndex + 24))
            attemptLastHeaderHex = Self.hexPrefix(header, 24)
            let cmd = u32(0), arg0 = u32(4), arg1 = u32(8)
            let len = Int(u32(12)), checksum = u32(16), magic = u32(20)
            guard magic == (cmd ^ 0xffff_ffff), len >= 0, len <= 16 * 1024 * 1024 else {
                if attemptFirstFrame.isEmpty {
                    attemptFirstFrame = "未知帧头"
                }
                log("ADB 帧头异常（策略 \(attemptStrategyName)，收到 \(attemptReceivedBytes) 字节），"
                    + "前 24 字节 hex：\(attemptLastHeaderHex)，断开连接")
                conn?.cancel()
                connectionLost("协议帧异常")
                return
            }
            guard recvBuffer.count >= 24 + len else { return }
            let payload = recvBuffer.subdata(in: (recvBuffer.startIndex + 24)..<(recvBuffer.startIndex + 24 + len))
            recvBuffer.removeFirst(24 + len)
            var sum: UInt32 = 0
            for b in payload { sum &+= UInt32(b) }
            guard sum == checksum else {
                if attemptFirstFrame.isEmpty {
                    attemptFirstFrame = Self.cmdName(cmd)
                }
                log("ADB 帧校验失败（策略 \(attemptStrategyName)，命令 \(Self.cmdName(cmd))，"
                    + "收到 \(attemptReceivedBytes) 字节），帧头 hex：\(attemptLastHeaderHex)，断开连接")
                conn?.cancel()
                connectionLost("协议校验失败")
                return
            }
            attemptFrameCount += 1
            if attemptFirstFrame.isEmpty {
                attemptFirstFrame = Self.cmdName(cmd)
                log("策略 \(attemptStrategyName)：首帧 \(attemptFirstFrame) arg0=\(arg0) arg1=\(arg1) payload=\(payload.count) 字节，累计收到 \(attemptReceivedBytes) 字节")
            }
            handleFrame(cmd: cmd, arg0: arg0, arg1: arg1, payload: payload)
        }
    }

    private func handleFrame(cmd: UInt32, arg0: UInt32, arg1: UInt32, payload: Data) {
        // 在 q 上调用
        switch cmd {
        case ADBCmd.cnxn:
            if !handshakeLocked {
                handshakeLocked = true
                lockedStrategyName = attemptStrategyName
                attemptLockedAt = Date()
                log("策略 \(attemptStrategyName) 收到 CNXN，已锁定该策略")
            }
            serverMaxPayload = max(4096, min(Int(arg1), 256 * 1024))
            let banner = String(data: payload, encoding: .utf8) ?? ""
            log("CNXN 握手成功（策略 \(attemptStrategyName)），车机 banner：\(banner.prefix(120))，maxPayload=\(serverMaxPayload)")
            handshakeDone = true
        case ADBCmd.auth:
            if !handshakeLocked {
                handshakeLocked = true
                lockedStrategyName = attemptStrategyName
                attemptLockedAt = Date()
                log("策略 \(attemptStrategyName) 收到 AUTH，已锁定该策略，不再切换")
            }
            guard arg0 == 1 else {
                log("收到未知 AUTH 类型 \(arg0)")
                return
            }
            if !sentSignature {
                sentSignature = true
                do {
                    let sig = try ADBKey.sign(token: payload)
                    log("收到 AUTH token，已用 Keychain 私钥签名回复")
                    setStatus("车机要求授权验证，已发送签名…")
                    sendFrame(cmd: ADBCmd.auth, arg0: 2, arg1: 0, payload: sig)
                } catch {
                    failHandshakeLocked(error)
                }
            } else if !sentPublicKey {
                sentPublicKey = true
                attemptPublicKeySentAt = Date()
                do {
                    let pub = try ADBKey.publicKeyPayload()
                    log("签名未被认识，发送公钥，等待车机屏幕授权弹窗")
                    setState(.waitingAuth)
                    setStatus("等待车机授权：请看车机屏幕，弹窗出现时点「允许」")
                    sendFrame(cmd: ADBCmd.auth, arg0: 3, arg1: 0, payload: pub)
                } catch {
                    failHandshakeLocked(error)
                }
            } else {
                log("发送公钥后又收到 AUTH token，判定授权被拒")
                failHandshakeLocked(ADBError.authRejected(
                    "授权被拒：车机没接受这台 iPhone 的授权。重新连接，弹窗出现时在车机屏幕点允许"))
                conn?.cancel()
            }
        case ADBCmd.okay:
            // arg0=车机 stream id，arg1=本地 stream id
            if let s = streams[arg1] {
                s.remoteId = arg0
                s.opened = true
                s.okayCount += 1
            }
        case ADBCmd.wrte:
            if let s = streams[arg1] {
                s.buffer.append(payload)
                // 流控确认
                sendFrame(cmd: ADBCmd.okay, arg0: s.localId, arg1: arg0, payload: Data())
            }
        case ADBCmd.clse:
            if let s = streams[arg1] {
                if !s.opened { s.openFailed = true }
                s.closed = true
                streams.removeValue(forKey: arg1)
            } else if !handshakeDone {
                failHandshakeLocked(ADBError.disconnected(
                    handshakeLocked
                        ? "收到 AUTH 后车机发 CLSE 关闭握手（策略 \(attemptStrategyName) 已锁定）"
                        : "CNXN 后被关闭（未收到 AUTH，车机发 CLSE，策略 \(attemptStrategyName)）"))
            }
        default:
            log("收到未知 ADB 命令 0x\(String(cmd, radix: 16))（策略 \(attemptStrategyName)），帧头 hex：\(attemptLastHeaderHex)")
        }
    }

    // MARK: 流操作
    private func openStream(service: String, timeout: TimeInterval = 10) async throws -> ADBStream {
        let stream: ADBStream = q.sync {
            let s = ADBStream(localId: nextLocalId)
            nextLocalId &+= 1
            if nextLocalId == 0 { nextLocalId = 1 }
            streams[s.localId] = s
            return s
        }
        sendFrame(cmd: ADBCmd.open, arg0: stream.localId, arg1: 0,
                  payload: Data("\(service)\0".utf8))
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let (opened, failed, closed) = q.sync { (stream.opened, stream.openFailed, stream.closed) }
            if opened { return stream }
            if failed || closed {
                throw ADBError.message("车机拒绝打开服务 \(service.prefix(40))（可能被 OSN 限制）")
            }
            if !q.sync(execute: { handshakeDone }) {
                throw ADBError.disconnected("连接已断开")
            }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        closeStream(stream)
        throw ADBError.timeout("打开服务 \(service.prefix(40)) 超时")
    }

    private func closeStream(_ s: ADBStream) {
        let remote = q.sync { s.remoteId }
        if remote != 0 {
            sendFrame(cmd: ADBCmd.clse, arg0: s.localId, arg1: remote, payload: Data())
        }
        q.async { [weak self] in
            s.closed = true
            self?.streams.removeValue(forKey: s.localId)
        }
    }

    /// 写一块并等 OKAY 流控确认，避免大文件/大输出卡死
    private func streamWrite(_ s: ADBStream, _ data: Data, timeout: TimeInterval = 30) async throws {
        let chunkSize = max(1024, min(q.sync { serverMaxPayload }, 64 * 1024))
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunkSize, data.count)
            let chunk = data.subdata(in: offset..<end)
            let before = q.sync { s.okayCount }
            let remote = q.sync { s.remoteId }
            sendFrame(cmd: ADBCmd.wrte, arg0: s.localId, arg1: remote, payload: chunk)
            q.sync { s.sentCount += 1 }
            let deadline = Date().addingTimeInterval(timeout)
            while q.sync(execute: { s.okayCount }) <= before {
                if q.sync(execute: { s.closed }) {
                    throw ADBError.disconnected("写入时车机关闭了流")
                }
                if Date() > deadline {
                    throw ADBError.timeout("写入车机超时（流控无确认）")
                }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            offset = end
        }
    }

    private func collectStream(_ s: ADBStream, timeout: TimeInterval,
                               maxBytes: Int = 32 * 1024 * 1024) async throws -> Data {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let (closed, count) = q.sync { (s.closed, s.buffer.count) }
            if count > maxBytes {
                closeStream(s)
                throw ADBError.message("车机返回数据过大（>\(maxBytes / 1024 / 1024)MB），已中止")
            }
            if closed {
                return q.sync { s.buffer }
            }
            if Date() > deadline {
                let partial = q.sync { s.buffer }
                closeStream(s)
                let tail = String(data: partial.suffix(300), encoding: .utf8) ?? ""
                throw ADBError.timeout("命令超时（\(Int(timeout)) 秒）\(tail.isEmpty ? "" : "，已收到：\(tail)")")
            }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
    }

    // MARK: 命令执行
    private func ensureConnected() async throws {
        if connected { return }
        let raw = carIP.isEmpty ? lastIP : carIP
        guard !raw.isEmpty else { throw ADBError.notConnected }
        guard let ip = Self.normalizeIPv4(raw) else {
            setState(.invalidAddress)
            throw ADBError.invalidAddress(
                "车机地址格式不对：「\(raw)」。填车机 WiFi 的 IPv4 地址，如 192.168.1.30")
        }
        try await connectInternal(ip: ip)
    }

    /// shell 命令，返回 (输出, 退出码)
    @discardableResult
    private func shellInternal(_ cmd: String, timeout: TimeInterval = 20,
                               ensure: Bool = true) async throws -> (String, Int?) {
        if ensure { try await ensureConnected() }
        let s = try await openStream(service: "shell:\(cmd); echo __XZ_EXIT__:$?")
        let data = try await collectStream(s, timeout: timeout)
        var text = (String(data: data, encoding: .utf8) ?? "")
            .replacingOccurrences(of: "\r\n", with: "\n")
        var exit: Int?
        if let r = text.range(of: "__XZ_EXIT__:") {
            let tail = text[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            exit = Int(tail.split(separator: "\n").first ?? "")
            text = String(text[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        log("$ \(cmd.prefix(90)) → exit=\(exit.map { String($0) } ?? "?") \(text.prefix(160))")
        return (text, exit)
    }

    /// exec 命令，二进制输出（截屏）
    private func execInternal(_ cmd: String, timeout: TimeInterval = 30) async throws -> Data {
        try await ensureConnected()
        let s = try await openStream(service: "exec:\(cmd)")
        let data = try await collectStream(s, timeout: timeout)
        log("exec \(cmd) → \(data.count) 字节")
        return data
    }

    private func shellOK(_ cmd: String, timeout: TimeInterval = 20) async throws -> String {
        let (out, exit) = try await shellInternal(cmd, timeout: timeout)
        if let exit, exit != 0 {
            throw ADBError.message(out.isEmpty ? "车机命令退出码 \(exit)" : out)
        }
        return out
    }

    /// ADB 命令页：用户手输命令走现有 shell 通道（串行队列，不与按键/安装并发）。
    /// 未连接直接明说先连接，不自动连接、不假装执行；超时返回 timedOut 并带已收到尾部。
    /// 命令包一层子 shell 再接 exit 标记，多行/管道/分号命令的退出码取最后一条。
    func runUserShell(_ cmd: String,
                      timeout: TimeInterval = 30) async throws -> ADBCommandResult {
        let trimmed = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ADBError.message("先输入命令")
        }
        guard connected else {
            throw ADBError.notConnected
        }
        let started = Date()
        do {
            let (out, exit) = try await enqueue { [weak self] () async throws -> (String, Int?) in
                guard let self else { throw ADBError.disconnected("连接已断开") }
                guard self.connected else { throw ADBError.notConnected }
                return try await self.shellInternal(
                    "(\(trimmed))", timeout: timeout, ensure: false)
            }
            return ADBCommandResult(
                output: out, exitCode: exit, timedOut: false,
                duration: Date().timeIntervalSince(started))
        } catch let error as ADBError {
            if case .timeout(let message) = error {
                log("ADB 命令超时（\(Int(timeout)) 秒）：\(trimmed.prefix(90))")
                return ADBCommandResult(
                    output: message, exitCode: nil, timedOut: true,
                    duration: Date().timeIntervalSince(started))
            }
            throw error
        }
    }

    // MARK: 设备信息
    func refreshInfo() {
        perform("读取车机信息") { [weak self] in
            guard let self else { return }
            try await self.ensureConnected()
            await self.refreshInfoInternal()
        }
    }
    private func refreshInfoInternal() async {
        do {
            let script = "echo MODEL=$(getprop ro.product.model); " +
                "echo BRAND=$(getprop ro.product.brand); " +
                "echo RELEASE=$(getprop ro.build.version.release); " +
                "echo SDK=$(getprop ro.build.version.sdk); " +
                "echo SIZE=$(wm size); echo DENSITY=$(wm density); " +
                "echo DF=$(df -k /data | tail -1); " +
                "echo BATT=$(dumpsys battery | grep -m1 level)"
            let (out, _) = try await shellInternal(script, timeout: 15)
            var kv: [String: String] = [:]
            for line in out.split(separator: "\n") {
                if let eq = line.firstIndex(of: "=") {
                    kv[String(line[..<eq])] = String(line[line.index(after: eq)...])
                        .trimmingCharacters(in: .whitespaces)
                }
            }
            let sizeText = kv["SIZE"] ?? ""
            // Override size 优先，其次 Physical size
            var w = 1920, h = 1080
            let nums = sizeText.split(whereSeparator: { !$0.isNumber && $0 != "x" })
                .compactMap { part -> (Int, Int)? in
                    let xy = part.split(separator: "x")
                    guard xy.count == 2, let a = Int(xy[0]), let b = Int(xy[1]) else { return nil }
                    return (a, b)
                }
            if let last = nums.last { w = last.0; h = last.1 }
            var storage = ""
            if let df = kv["DF"] {
                let cols = df.split(separator: " ").map { String($0) }
                // Filesystem 1K-blocks Used Available Use% Mounted
                if cols.count >= 4, let total = Double(cols[1]), let avail = Double(cols[3]) {
                    storage = String(format: "总 %.1f GB · 可用 %.1f GB",
                                     total / 1024 / 1024, avail / 1024 / 1024)
                }
            }
            let batt = (kv["BATT"] ?? "").split(whereSeparator: { !$0.isNumber }).last.map { "\($0)%" } ?? ""
            await MainActor.run {
                self.model = [kv["BRAND"] ?? "", kv["MODEL"] ?? ""]
                    .filter { !$0.isEmpty }.joined(separator: " ")
                self.androidVersion = kv["RELEASE"] ?? ""
                self.sdkVersion = kv["SDK"] ?? ""
                self.resolution = "\(w)×\(h)"
                self.screenW = w; self.screenH = h
                self.density = (kv["DENSITY"] ?? "")
                    .replacingOccurrences(of: "Physical density:", with: "")
                    .replacingOccurrences(of: "Override density:", with: "覆盖")
                    .trimmingCharacters(in: .whitespaces)
                self.storageText = storage
                self.batteryText = batt
            }
            log("车机信息：\(model) Android \(androidVersion) \(resolution)")
            // v1.5.7：不再自动检测 OsnPlay 等旧接收端，改查自研桥接装没装
            await checkBridgeInternal()
        } catch {
            setStatus("读取车机信息失败：\(error.localizedDescription)")
        }
    }

    // MARK: 扫描 5555
    func scan() {
        guard !scanning else { return }
        refreshPhoneIP()
        guard let myIP = localWiFiIP(), let base = Self.subnetBase(myIP) else {
            setStatus("拿不到手机 WiFi IP，确认手机连着家里 WiFi 或开着热点、且已允许本地网络权限，再扫描")
            return
        }
        DispatchQueue.main.async {
            self.scanning = true
            self.found = []
            self.phoneIP = myIP
        }
        setStatus("手机 IP \(myIP)，先探领克固定地址 198.18.34.15，再扫 \(base).0/24（网关 \(base).1 优先）…")
        log("扫描开始：手机 IP \(myIP)，先探 198.18.34.15，再扫网段 \(base).0/24")
        Task {
            var hits: [String] = []
            // 领克车机 ADB 固定内网地址，手机连车机热点时优先探它
            if await Self.probe5555("198.18.34.15") {
                hits.append("198.18.34.15")
                await MainActor.run { self.found = [FoundCar(ip: "198.18.34.15")] }
                self.setStatus("领克固定地址 198.18.34.15 的 5555 开放，点选连接；继续扫其余地址…")
                self.log("扫描命中领克固定地址 198.18.34.15:5555")
            }
            // 再探网关 .1，命中立刻显示
            let gateway = "\(base).1"
            if gateway != myIP, await Self.probe5555(gateway) {
                hits.append(gateway)
                let soFar = hits
                await MainActor.run { self.found = soFar.map { FoundCar(ip: $0) } }
                self.setStatus("网关 \(gateway) 的 5555 开放，点选连接；继续扫其余地址…")
                self.log("扫描命中网关 \(gateway):5555")
            }
            let ips = (2...254).map { "\(base).\($0)" }.filter { $0 != myIP }
            for batchStart in stride(from: 0, to: ips.count, by: 32) {
                let batch = Array(ips[batchStart..<min(batchStart + 32, ips.count)])
                let batchHits = await withTaskGroup(of: String?.self) { group in
                    for ip in batch {
                        group.addTask { (await Self.probe5555(ip)) ? ip : nil }
                    }
                    var r: [String] = []
                    for await v in group { if let v { r.append(v) } }
                    return r
                }
                hits.append(contentsOf: batchHits)
                // 领克固定地址最前，其次网关 .1，其余按末段数字
                let sorted = hits.sorted {
                    if $0 == "198.18.34.15" { return true }
                    if $1 == "198.18.34.15" { return false }
                    let a = Int($0.split(separator: ".").last ?? "0") ?? 0
                    let b = Int($1.split(separator: ".").last ?? "0") ?? 0
                    if a == 1 { return true }
                    if b == 1 { return false }
                    return a < b
                }
                await MainActor.run { self.found = sorted.map { FoundCar(ip: $0) } }
            }
            await MainActor.run { self.scanning = false }
            if hits.isEmpty {
                setStatus("没扫到开放 5555 的设备（已强制走 WiFi 扫描，手机 \(myIP)）：确认 iPhone 已连车机热点、WiFi 图标在后重扫，或手动填 198.18.34.15 连接看路径与握手诊断；热点网关如 192.168.15.1 超时不代表 ADB 没开，别的地址找不到车机")
            } else {
                setStatus("扫到 \(hits.count) 台开放 5555 的设备，点选连接（未验证是否为车机）")
            }
        }
    }

    private static func probe5555(_ ip: String) async -> Bool {
        await withCheckedContinuation { cont in
            let c = NWConnection(host: NWEndpoint.Host(ip),
                                 port: NWEndpoint.Port(rawValue: 5555)!,
                                 using: tcpParameters())
            let lock = NSLock()
            var done = false
            func finish(_ ok: Bool) {
                lock.lock()
                if done { lock.unlock(); return }
                done = true
                lock.unlock()
                c.cancel()
                cont.resume(returning: ok)
            }
            c.stateUpdateHandler = { st in
                switch st {
                case .ready: finish(true)
                case .failed, .cancelled: finish(false)
                case .waiting(let e):
                    if case .posix(let code) = e, code == .ECONNREFUSED { finish(false) }
                default: break
                }
            }
            c.start(queue: .global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) { finish(false) }
        }
    }

    // MARK: 遥控按键
    func key(_ code: Int, _ label: String) {
        perform(label) { [weak self] in
            guard let self else { return }
            _ = try await self.shellInternal("input keyevent \(code)", timeout: 8)
        }
    }
    func tap(x: Int, y: Int) {
        perform("点按") { [weak self] in
            guard let self else { return }
            _ = try await self.shellInternal("input tap \(x) \(y)", timeout: 8)
            self.setStatus("已点按车机 (\(x), \(y))")
        }
    }
    func longPress(x: Int, y: Int) {
        perform("长按") { [weak self] in
            guard let self else { return }
            _ = try await self.shellInternal("input swipe \(x) \(y) \(x) \(y) 650", timeout: 8)
            self.setStatus("已长按车机 (\(x), \(y))")
        }
    }
    func swipe(x1: Int, y1: Int, x2: Int, y2: Int, durationMs: Int = 280) {
        perform("滑动") { [weak self] in
            guard let self else { return }
            _ = try await self.shellInternal(
                "input swipe \(x1) \(y1) \(x2) \(y2) \(durationMs)", timeout: 8)
        }
    }

    /// 键盘输入：只支持 ASCII（input text 限制），中文明确报错不假装
    func sendText(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let allowed = CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 .,_@:/-+")
        guard t.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            setStatus("车机键盘直发只支持英文/数字/常用符号，中文请用车机输入法或语音输入")
            return
        }
        let encoded = t.replacingOccurrences(of: " ", with: "%s")
        perform("发送文字") { [weak self] in
            guard let self else { return }
            _ = try await self.shellOK("input text '\(encoded)'", timeout: 8)
            self.setStatus("已发送文字到车机")
        }
    }

    // MARK: 截屏
    func screenshot() {
        perform("截屏") { [weak self] in
            guard let self else { return }
            await MainActor.run { self.busy = true }
            defer { DispatchQueue.main.async { self.busy = false } }
            let data = try await self.execInternal("screencap -p", timeout: 30)
            guard data.count > 8, data.prefix(4) == Data([0x89, 0x50, 0x4e, 0x47]) else {
                let preview = String(data: data.prefix(200), encoding: .utf8) ?? "\(data.count) 字节非 PNG"
                throw ADBError.message("截屏返回不是图片：\(preview)")
            }
            await MainActor.run {
                self.screenshotData = data
                self.screenshotTick += 1
            }
            self.setStatus("截屏成功（\(data.count / 1024) KB）")
        }
    }

    // MARK: 屏幕转正（投屏/monkey 会触发 180° 翻转）
    // v1.5.4 只 put user_rotation 0 实测不够：accelerometer_rotation 自动旋转开着时，
    // 重力感应会立刻把方向翻回去（屏幕物理安装就是反的）。v1.5.5 改为先关自动旋转再转正。
    /// 手动救屏按钮
    func fixScreenRotation() {
        perform("屏幕转正") { [weak self] in
            guard let self else { return }
            let result = await self.fixRotationInternal(reason: "手动点屏幕转正")
            self.setStatus(result)
        }
    }
    /// 恢复自动旋转（转正会锁方向，竖屏应用可能不再自动转，用户可一键恢复）
    func restoreAutoRotation() {
        perform("恢复自动旋转") { [weak self] in
            guard let self else { return }
            do {
                let script = "settings put system accelerometer_rotation 1; " +
                    "echo ACC1=$(settings get system accelerometer_rotation); " +
                    "echo ROT1=$(settings get system user_rotation)"
                let (out, exit) = try await self.shellInternal(script, timeout: 10)
                let acc = Self.rotationValue(from: out, key: "ACC1")
                let rot = Self.rotationValue(from: out, key: "ROT1")
                self.log("恢复自动旋转：put exit=\(exit.map { String($0) } ?? "?")，读回 accelerometer_rotation=\(acc ?? "无")，user_rotation=\(rot ?? "无")")
                if acc == "1" {
                    self.setStatus("已恢复自动旋转（accelerometer_rotation=1，user_rotation=\(rot ?? "无")）；屏幕若再颠倒，点「屏幕转正」")
                } else {
                    self.setStatus("恢复自动旋转未确认：读回 accelerometer_rotation=\(acc ?? "无")，看诊断日志")
                }
            } catch {
                self.log("恢复自动旋转失败：\(error.localizedDescription)")
                self.setStatus("恢复自动旋转失败：\(error.localizedDescription)")
            }
        }
    }

    /// 转正序列：读原值 → 关自动旋转 → user_rotation 0 → 读回 + dumpsys 实际方向记诊断。
    /// 读回非 0/0 时整套补执行一次。本版不盲目改 user_rotation 2：
    /// 若读回已是 0/0 但屏幕仍颠倒，靠 dumpsys rotation 行判断下一步。
    @discardableResult
    private func fixRotationInternal(reason: String, ensure: Bool = true) async -> String {
        let script = "echo ACC0=$(settings get system accelerometer_rotation); " +
            "echo ROT0=$(settings get system user_rotation); " +
            "settings put system accelerometer_rotation 0; echo ACCPUT:$?; " +
            "settings put system user_rotation 0; echo ROTPUT:$?; " +
            "echo ACC1=$(settings get system accelerometer_rotation); " +
            "echo ROT1=$(settings get system user_rotation); " +
            "dumpsys display 2>/dev/null | grep -i rotation | head -5; " +
            "dumpsys window displays 2>/dev/null | grep -i rotation | head -5; true"
        do {
            var (out, exit) = try await shellInternal(script, timeout: 20, ensure: ensure)
            var acc = Self.rotationValue(from: out, key: "ACC1")
            var rot = Self.rotationValue(from: out, key: "ROT1")
            log("屏幕转正（\(reason)）：原值 accelerometer_rotation=\(Self.rotationValue(from: out, key: "ACC0") ?? "无")、user_rotation=\(Self.rotationValue(from: out, key: "ROT0") ?? "无")；put exit=\(exit.map { String($0) } ?? "?")（ACC \(Self.rotationValue(from: out, key: "ACCPUT") ?? "?") / ROT \(Self.rotationValue(from: out, key: "ROTPUT") ?? "?")），读回 accelerometer_rotation=\(acc ?? "无")、user_rotation=\(rot ?? "无")")
            log("屏幕转正（\(reason)）实际显示方向：\(Self.rotationLines(from: out))")
            if acc != "0" || rot != "0" {
                log("屏幕转正（\(reason)）：读回非 0/0，整套补执行一次")
                (out, exit) = try await shellInternal(script, timeout: 20, ensure: ensure)
                acc = Self.rotationValue(from: out, key: "ACC1")
                rot = Self.rotationValue(from: out, key: "ROT1")
                log("屏幕转正（\(reason)）补执行后：exit=\(exit.map { String($0) } ?? "?")，读回 accelerometer_rotation=\(acc ?? "无")、user_rotation=\(rot ?? "无")；实际显示方向：\(Self.rotationLines(from: out))")
            }
            if acc == "0" && rot == "0" {
                return "屏幕已转正并锁方向（accelerometer_rotation=0、user_rotation=0，\(reason)）；竖屏应用若不自动转，点「恢复自动旋转」"
            }
            return "屏幕转正未确认：读回 accelerometer_rotation=\(acc ?? "无")、user_rotation=\(rot ?? "无")（\(reason)），看车机屏幕，没正再点「屏幕转正」并把诊断日志发来"
        } catch {
            log("屏幕转正（\(reason)）失败：\(error.localizedDescription)")
            return "屏幕转正失败（\(reason)）：\(error.localizedDescription)"
        }
    }
    private static func rotationValue(from out: String, key: String) -> String? {
        for line in out.split(separator: "\n") where line.hasPrefix(key + "=") || line.hasPrefix(key + ":") {
            let v = line.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : v
        }
        return nil
    }
    /// dumpsys 输出里带 rotation 的行（排除我方 echo 标记行），拼成一行记诊断
    private static func rotationLines(from out: String) -> String {
        let markers = ["ACC0", "ROT0", "ACCPUT", "ROTPUT", "ACC1", "ROT1"]
        let lines = out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.lowercased().contains("rotation") }
            .filter { line in !markers.contains(where: { line.hasPrefix($0 + "=") || line.hasPrefix($0 + ":") }) }
        return lines.isEmpty ? "dumpsys 无 rotation 行（命令可能被 OSN 限制）"
            : lines.prefix(6).joined(separator: " | ")
    }

    // MARK: 启动应用（禁用 monkey：OSN 上带 monkey 的命令会触发屏幕 180° 翻转）
    /// 解析 launcher component 后 am start -n 启动；解析不到明说，不 fallback 到 monkey。
    private func launchPackageInternal(_ package: String, displayName: String) async throws {
        guard package.allSatisfy({ $0.isLetter || $0.isNumber || "._".contains($0) }) else {
            throw ADBError.message("包名不合法：\(package)")
        }
        var component: String?
        // 路线一：cmd package resolve-activity --brief
        if let (out, _) = try? await shellInternal(
            "cmd package resolve-activity --brief -a android.intent.action.MAIN " +
            "-c android.intent.category.LAUNCHER \(package)", timeout: 15) {
            component = Self.parseComponent(from: out, package: package)
            log("resolve-activity \(package) → \(component ?? "未解析到")")
        }
        // 路线二：query-activities
        if component == nil,
           let (out, _) = try? await shellInternal(
            "cmd package query-activities --brief -a android.intent.action.MAIN " +
            "-c android.intent.category.LAUNCHER \(package)", timeout: 15) {
            component = Self.parseComponent(from: out, package: package)
            log("query-activities \(package) → \(component ?? "未解析到")")
        }
        guard let comp = component else {
            throw ADBError.message(
                "没解析到 \(displayName)（\(package)）的启动界面，车机上手动点开它；" +
                "为避免屏幕翻转已禁用 monkey 启动，看诊断日志")
        }
        let (out, exit) = try await shellInternal("am start -n \(comp)", timeout: 15)
        log("am start -n \(comp) exit=\(exit.map { String($0) } ?? "?") 返回：\(out.prefix(200))")
        if out.contains("Error") || out.contains("Exception") || (exit ?? 0) != 0 {
            throw ADBError.message(out.isEmpty
                ? "车机拒绝启动 \(displayName)（exit=\(exit ?? -1)）" : out)
        }
    }
    /// 从 resolve/query 输出里挑 "包名/Activity" 一行并校验字符集防注入
    private static func parseComponent(from out: String, package: String) -> String? {
        for raw in out.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(package + "/") else { continue }
            let comp = line.split(separator: " ").first.map { String($0) } ?? line
            let ok = comp.allSatisfy {
                $0.isLetter || $0.isNumber || "._$/".contains($0)
            }
            if ok, comp.count > package.count + 1 { return comp }
        }
        return nil
    }

    // MARK: 应用管理
    /// 常见包名内置对照名（兜底，界面标注「内置对照名」，不是车机读回的真实名）
    static let knownAppNames: [String: String] = [
        "com.android.settings": "设置",
        "com.autonavi.amapauto": "高德地图车机版",
        "com.apple.android.music": "Apple Music",
        "com.sinvee.babybus.story": "OsnPlay",
        "com.shihab.osnplay": "OsnPlay",
        "com.shilapi.xcertplay": "DiPlay",
        "com.shihab.diplay": "DiPlay",
        "com.kugou.android.auto": "LynkCo-Link",
        "run.jianyun.coplay": "CoPlay",
        "com.tcl.browser": "浏览器",
        "bin.mt.plus.canary": "MT管理器",
        "com.android.chrome": "Chrome",
        "com.android.vending": "Google Play",
        "com.google.android.gms": "Google 服务",
        "com.android.systemui": "系统界面",
        "com.android.packageinstaller": "软件包安装程序",
        "com.android.providers.downloads": "下载管理",
        "com.android.bluetooth": "蓝牙",
        "com.android.camera2": "相机",
        "com.android.gallery3d": "图库",
        "com.android.music": "音乐",
        "com.android.deskclock": "时钟",
        "com.android.calculator2": "计算器",
        "com.android.calendar": "日历",
        "com.android.contacts": "联系人",
        "com.android.dialer": "电话",
        "com.android.mms": "短信",
        "com.android.email": "邮件",
        "com.android.shell": "Shell",
        "com.android.webview": "Android System WebView",
        "com.google.android.webview": "Android System WebView",
        "com.android.inputmethod.latin": "输入法",
        "com.sohu.inputmethod.sogou": "搜狗输入法",
        "com.baidu.input": "百度输入法",
        "com.iflytek.inputmethod": "讯飞输入法",
        "com.tencent.mm": "微信",
        "com.tencent.mobileqq": "QQ",
        "com.netease.cloudmusic": "网易云音乐",
        "com.tencent.qqmusic": "QQ音乐",
        "com.kugou.android": "酷狗音乐",
        "com.baidu.BaiduMap": "百度地图",
        "com.autonavi.minimap": "高德地图",
        "com.tencent.map": "腾讯地图",
        "tv.danmaku.bili": "哔哩哔哩",
        "com.qiyi.video": "爱奇艺",
        "com.tencent.qqlive": "腾讯视频",
        "com.youku.phone": "优酷",
        "com.ss.android.ugc.aweme": "抖音",
        "com.smile.gifmaker": "快手",
        "com.xingin.xhs": "小红书"
    ]

    func loadApps() {
        perform("读取应用列表") { [weak self] in
            guard let self else { return }
            await MainActor.run { self.appsLoading = true }
            defer { DispatchQueue.main.async { self.appsLoading = false } }
            // 分类以 pm -3（第三方）/ -s（系统）为准，不再按路径猜
            let script = "echo __THIRD__; pm list packages -3; " +
                "echo __SYSTEM__; pm list packages -s; " +
                "echo __PATHS__; pm list packages -f"
            let out = try await self.shellOK(script, timeout: 40)
            var third = Set<String>(), system = Set<String>()
            var paths: [String: String] = [:]
            var section = ""
            for line in out.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t == "__THIRD__" || t == "__SYSTEM__" || t == "__PATHS__" {
                    section = t; continue
                }
                guard t.hasPrefix("package:") else { continue }
                let body = String(t.dropFirst("package:".count))
                if section == "__PATHS__" {
                    // package:/data/app/xxx/base.apk=com.example
                    guard let eq = body.lastIndex(of: "=") else { continue }
                    let path = String(body[..<eq])
                    let pkg = String(body[body.index(after: eq)...])
                        .trimmingCharacters(in: .whitespaces)
                    if !pkg.isEmpty { paths[pkg] = path }
                } else if section == "__THIRD__" {
                    third.insert(body)
                } else if section == "__SYSTEM__" {
                    system.insert(body)
                }
            }
            let cache = UserDefaults.standard
                .dictionary(forKey: "carAppNames") as? [String: String] ?? [:]
            let verCache = UserDefaults.standard
                .dictionary(forKey: "carAppVersions") as? [String: String] ?? [:]
            var list: [CarApp] = []
            for pkg in Set(paths.keys).union(third).union(system) {
                let path = paths[pkg] ?? ""
                let isSystem: Bool
                if system.contains(pkg) { isSystem = true }
                else if third.contains(pkg) { isSystem = false }
                else {
                    isSystem = path.hasPrefix("/system") || path.hasPrefix("/vendor")
                        || path.hasPrefix("/product") || path.hasPrefix("/apex")
                        || path.hasPrefix("/oem") || path.hasPrefix("/odm")
                }
                var app = CarApp(package: pkg, isSystem: isSystem, apkPath: path)
                if let v = verCache[pkg] {
                    let parts = v.split(separator: "|", maxSplits: 1)
                    if parts.count == 2 {
                        app.versionName = String(parts[0])
                        app.versionCode = String(parts[1])
                    }
                }
                if let cached = cache[pkg], !cached.isEmpty {
                    app.name = cached
                } else if let known = Self.knownAppNames[pkg] {
                    app.name = known
                    app.nameIsBuiltin = true
                }
                list.append(app)
            }
            Self.sortApps(&list)
            let snapshot = list
            await MainActor.run { self.apps = snapshot }
            self.setStatus("读到 \(list.count) 个车机应用（第三方 \(list.filter { !$0.isSystem }.count) 个），应用名与版本号后台补齐中")
            self.log("应用列表：共 \(list.count)，第三方 \(third.count)，系统 \(system.count)")
            // 名字异步补，不堵列表、不占操作队列
            Task { [weak self] in await self?.enrichAppNames(snapshot) }
        }
    }
    private static func sortApps(_ list: inout [CarApp]) {
        list.sort {
            if $0.isSystem != $1.isSystem { return !$0.isSystem }
            return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    /// 异步补真实应用名：dumpsys label → 拉 base.apk 解析 manifest label/resources.arsc。
    /// 只补第三方且还没真实名的；结果缓存，下次秒显。失败逐条记诊断，不卡列表。
    private func enrichAppNames(_ snapshot: [CarApp]) async {
        // 版本号全部应用都要；应用名只补第三方缺真实名的
        let targets = snapshot
        guard !targets.isEmpty else {
            await MainActor.run { self.appsNameStatus = "" }
            return
        }
        var cache = UserDefaults.standard
            .dictionary(forKey: "carAppNames") as? [String: String] ?? [:]
        var verCache = UserDefaults.standard
            .dictionary(forKey: "carAppVersions") as? [String: String] ?? [:]
        var done = 0, got = 0, gotVer = 0
        for app in targets {
            done += 1
            await MainActor.run {
                self.appsNameStatus = "正在读取应用信息 \(done)/\(targets.count)（\(app.package)）"
            }
            var label: String?
            var vName = "", vCode = ""
            // 一次 dumpsys 同时拿 label + versionName + versionCode
            if let (out, _) = try? await shellInternal(
                "dumpsys package \(app.package) | grep -i -m6 -E 'label|versionName|versionCode'",
                timeout: 15) {
                label = Self.parseDumpsysLabel(out)
                (vName, vCode) = Self.parseDumpsysVersion(out)
            }
            if !vName.isEmpty || !vCode.isEmpty {
                gotVer += 1
                verCache[app.package] = "\(vName)|\(vCode)"
                UserDefaults.standard.set(verCache, forKey: "carAppVersions")
                await MainActor.run {
                    if let i = self.apps.firstIndex(where: { $0.package == app.package }) {
                        if !vName.isEmpty { self.apps[i].versionName = vName }
                        if !vCode.isEmpty { self.apps[i].versionCode = vCode }
                    }
                }
            }
            let needName = !app.isSystem && (app.name.isEmpty || app.nameIsBuiltin)
            guard needName else { continue }
            // 拉 base.apk 在 iOS 端解析 label
            if label == nil, !app.apkPath.isEmpty {
                label = await labelFromAPK(app)
            }
            guard let name = label, !name.isEmpty, name != app.package else {
                log("应用名未读到：\(app.package)（保留\(app.nameIsBuiltin ? "内置对照名" : "包名")）")
                continue
            }
            got += 1
            cache[app.package] = name
            UserDefaults.standard.set(cache, forKey: "carAppNames")
            await MainActor.run {
                if let i = self.apps.firstIndex(where: { $0.package == app.package }) {
                    self.apps[i].name = name
                    self.apps[i].nameIsBuiltin = false
                    Self.sortApps(&self.apps)
                }
            }
            log("应用名：\(app.package) = \(name)")
        }
        await MainActor.run { self.appsNameStatus = "" }
        log("应用信息补齐完成：共 \(targets.count) 个，版本号读到 \(gotVer) 个，真实名补到 \(got) 个")
        setStatus("应用信息已补齐：版本号 \(gotVer)/\(targets.count)（已缓存，下次秒显）")
    }
    private static func parseDumpsysVersion(_ out: String) -> (String, String) {
        var vName = "", vCode = ""
        for line in out.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if vName.isEmpty, t.hasPrefix("versionName=") {
                vName = String(t.dropFirst("versionName=".count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            } else if vCode.isEmpty, t.contains("versionCode=") {
                // 形如 versionCode=123 minSdk=28 targetSdk=28
                if let r = t.range(of: "versionCode=") {
                    let rest = t[r.upperBound...]
                    vCode = String(rest.prefix { $0.isNumber })
                }
            }
        }
        return (vName, vCode)
    }
    private static func parseDumpsysLabel(_ out: String) -> String? {
        for line in out.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let eq = t.firstIndex(of: "=") else { continue }
            let key = t[..<eq].lowercased()
            guard key.contains("label") else { continue }
            let v = t[t.index(after: eq)...]
                .trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            if !v.isEmpty, !v.hasPrefix("res/"), !v.hasPrefix("0x"),
               v.lowercased() != "null" {
                return v
            }
        }
        return nil
    }
    /// 拉取 base.apk（限 30MB）解析 label；过大/失败明说记诊断
    private func labelFromAPK(_ app: CarApp) async -> String? {
        do {
            let (sizeOut, _) = try await shellInternal(
                "stat -c %s '\(app.apkPath)' 2>/dev/null || wc -c < '\(app.apkPath)'",
                timeout: 15)
            let size = Int(sizeOut.split(whereSeparator: { !$0.isNumber }).first ?? "") ?? 0
            if size > 30 * 1024 * 1024 {
                log("应用名跳过拉包：\(app.package) APK \(size / 1024 / 1024)MB 过大")
                return nil
            }
            let data = try await execInternal("cat '\(app.apkPath)'", timeout: 120)
            guard data.count > 4, data.prefix(2) == Data([0x50, 0x4b]) else {
                log("应用名拉包失败：\(app.package) 返回 \(data.count) 字节非 APK")
                return nil
            }
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("xz-label-\(app.package).apk")
            try data.write(to: tmp)
            defer { try? FileManager.default.removeItem(at: tmp) }
            let info = try APKParser.parse(file: tmp)
            if let label = info.label, !label.isEmpty { return label }
            log("应用名解析无 label：\(app.package)")
            return nil
        } catch {
            log("应用名拉包/解析失败 \(app.package)：\(error.localizedDescription)")
            return nil
        }
    }

    func openApp(_ app: CarApp) {
        perform("打开应用") { [weak self] in
            guard let self else { return }
            try await self.launchPackageInternal(app.package, displayName: app.displayName)
            let rot = await self.fixRotationInternal(reason: "打开应用后")
            self.setStatus("已在车机打开 \(app.displayName)；\(rot)")
        }
    }
    func forceStop(_ app: CarApp) {
        perform("强停应用") { [weak self] in
            guard let self else { return }
            _ = try await self.shellOK("am force-stop \(app.package)", timeout: 15)
            if Self.knownReceivers.contains(where: { $0.package == app.package }) {
                let rot = await self.fixRotationInternal(reason: "退出/强停镜像接收端后")
                self.setStatus("已强停 \(app.displayName)；\(rot)")
            } else {
                self.setStatus("已强停 \(app.displayName)")
            }
        }
    }
    func clearCache(_ app: CarApp) {
        perform("清缓存") { [weak self] in
            guard let self else { return }
            let (out, exit) = try await self.shellInternal(
                "pm clear --cache-only \(app.package)", timeout: 20)
            if out.contains("Success") {
                self.setStatus("已清 \(app.displayName) 缓存")
            } else {
                throw ADBError.message(
                    "清缓存未成功（exit=\(exit.map { String($0) } ?? "?")）：\(out.isEmpty ? "车机无返回，OSN 可能不支持 --cache-only" : out)")
            }
        }
    }
    func clearData(_ app: CarApp) {
        perform("清数据") { [weak self] in
            guard let self else { return }
            let out = try await self.shellInternal("pm clear \(app.package)", timeout: 20).0
            if out.contains("Success") {
                self.setStatus("已清 \(app.displayName) 数据")
            } else {
                throw ADBError.message(out.isEmpty ? "清数据无返回" : out)
            }
        }
    }
    func uninstall(_ app: CarApp) {
        guard !app.isSystem else {
            setStatus("系统应用不卸载，避免影响车机功能")
            return
        }
        perform("卸载应用") { [weak self] in
            guard let self else { return }
            let out = try await self.shellInternal("pm uninstall \(app.package)", timeout: 60).0
            if out.contains("Success") {
                await MainActor.run { self.apps.removeAll { $0.package == app.package } }
                self.setStatus("已卸载 \(app.displayName)")
            } else {
                throw ADBError.message(out.isEmpty ? "卸载无返回，OSN 可能限制卸载" : out)
            }
        }
    }

    /// 深度清理：只做安全的清缓存空间 + 杀后台，不删应用、不改系统设置
    func deepClean() {
        perform("深度清理") { [weak self] in
            guard let self else { return }
            await MainActor.run { self.busy = true }
            defer { DispatchQueue.main.async { self.busy = false } }
            let trim = try await self.shellInternal("pm trim-caches 1073741824", timeout: 60)
            let kill = try await self.shellInternal("am kill-all", timeout: 20)
            self.log("trim-caches exit=\(trim.1.map { String($0) } ?? "?") \(trim.0)")
            self.log("am kill-all exit=\(kill.1.map { String($0) } ?? "?") \(kill.0)")
            await self.refreshInfoInternal()
            self.setStatus("深度清理完成：已请求释放缓存空间并结束后台进程")
        }
    }

    /// 视频链接投屏：默认走桥接内置全屏播放器（车机独立拉流），
    /// 浏览器/其他播放器为次选 VIEW intent；命令结果进诊断，不假装已播放
    func openLink(_ url: String, mode: CarLinkMode = .bridge, title: String = "") {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard u.hasPrefix("http://") || u.hasPrefix("https://") else {
            setStatus("链接要以 http:// 或 https:// 开头")
            return
        }
        guard !u.contains(" "), !u.contains("\n"), !u.contains("\r") else {
            setStatus("链接里不能有空格或换行，先检查粘贴的链接")
            return
        }
        // 单引号包裹 + 转义内部单引号，防 shell 注入
        let escaped = u.replacingOccurrences(of: "'", with: "'\\''")
        let lower = u.lowercased()
        let mime: String = {
            if lower.contains(".m3u8") { return "application/x-mpegURL" }
            if lower.contains(".mp4") || lower.contains(".m4v") { return "video/mp4" }
            if lower.contains(".mkv") { return "video/x-matroska" }
            if lower.contains(".mov") { return "video/quicktime" }
            return "video/*"
        }()
        let cmd: String = {
            switch mode {
            case .bridge:
                return "am start -n \(BridgeShared.bridgePackage)/.PlayerActivity --es url '\(escaped)'"
            case .browser:
                return "am start -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d '\(escaped)'"
            case .player:
                return "am start -a android.intent.action.VIEW -d '\(escaped)' -t '\(mime)'"
            }
        }()
        perform("视频链接投屏") { [weak self] in
            guard let self else { return }
            if mode == .bridge {
                await self.checkBridgeInternal()
                guard self.bridgeInstalled == true else {
                    await MainActor.run {
                        self.bridgeStatus = "车机还没装小智桥接，先点上方「一键安装/更新桥接」装好，再投链接就能全屏播放"
                    }
                    throw ADBError.message(
                        "车机还没装小智桥接，先点上方「一键安装/更新桥接」，装好再投链接")
                }
            }
            let (out, exit) = try await self.shellInternal(cmd, timeout: 15)
            self.log("投屏命令（\(mode.title)）exit=\(exit.map { String($0) } ?? "?") 返回：\(out)")
            if out.contains("Error") || out.contains("Exception")
                || out.contains("No Activity found") || (exit ?? 0) != 0 {
                throw ADBError.message(out.isEmpty
                    ? "车机拒绝打开链接（exit=\(exit ?? -1)），换打开方式再试" : out)
            }
            await MainActor.run {
                let entry = CastHistoryCodec.encode(
                    title: title.isEmpty ? (URL(string: u)?.lastPathComponent ?? "") : title, url: u)
                self.castHistory.removeAll { CastHistoryCodec.decode($0).url == u }
                self.castHistory.insert(entry, at: 0)
                if self.castHistory.count > 20 {
                    self.castHistory = Array(self.castHistory.prefix(20))
                }
                UserDefaults.standard.set(self.castHistory, forKey: "carCastHistory")
            }
            let rot = await self.fixRotationInternal(reason: "视频链接投屏后")
            self.setStatus(mode == .bridge
                ? "已把链接发到桥接全屏播放器，车机自己拉流播放，可切后台玩手机；下方播放控制可暂停/快进/音量；\(rot)"
                : "已把链接发到车机（\(mode.title)），车机独立播放，可切后台玩手机；看车机屏幕确认是否开始播放；\(rot)")
        }
    }
    func deleteHistory(_ url: String) {
        castHistory.removeAll { $0 == url }
        UserDefaults.standard.set(castHistory, forKey: "carCastHistory")
    }
    func clearHistory() {
        castHistory = []
        UserDefaults.standard.removeObject(forKey: "carCastHistory")
    }

    // MARK: 镜像接收端检测（只检测/拉起，不擅自安装）
    static let knownReceivers: [MirrorReceiver] = [
        MirrorReceiver(name: "OsnPlay（CarPlay 接收端）", package: "com.sinvee.babybus.story"),
        MirrorReceiver(name: "OsnPlay（CarPlay 接收端）", package: "com.sinyee.babybus.story"),
        MirrorReceiver(name: "OsnPlay（CarPlay 接收端）", package: "com.shihab.osnplay"),
        MirrorReceiver(name: "DiPlay（CarPlay 接收端）", package: "com.shilapi.xcertplay"),
        MirrorReceiver(name: "DiPlay（CarPlay 接收端）", package: "com.shihab.diplay"),
        MirrorReceiver(name: "LynkCo-Link（互联接收端）", package: "com.kugou.android.auto"),
        MirrorReceiver(name: "CoPlay（CarPlay 接收端）", package: "run.jianyun.coplay")
    ]

    func detectMirrorReceivers() {
        perform("检测镜像接收端") { [weak self] in
            guard let self else { return }
            try await self.ensureConnected()
            await self.detectMirrorInternal()
        }
    }
    private func detectMirrorInternal() async {
        await MainActor.run { self.mirrorChecking = true }
        defer { DispatchQueue.main.async { self.mirrorChecking = false } }
        let pkgs = Self.knownReceivers.map { $0.package }.joined(separator: " ")
        do {
            let (out, _) = try await shellInternal(
                "for p in \(pkgs); do pm path $p >/dev/null 2>&1 && echo FOUND:$p; done; true",
                timeout: 20)
            let foundPkgs = Set(out.split(separator: "\n")
                .filter { $0.hasPrefix("FOUND:") }
                .map { String($0.dropFirst("FOUND:".count)) })
            let found = Self.knownReceivers.filter { foundPkgs.contains($0.package) }
            await MainActor.run {
                self.mirrorReceivers = found
                self.mirrorChecked = true
            }
            if found.isEmpty {
                log("镜像接收端检测：未装已知接收端（\(pkgs)）")
            } else {
                log("镜像接收端检测：已装 \(found.map { "\($0.name) \($0.package)" }.joined(separator: ", "))")
            }
        } catch {
            await MainActor.run { self.mirrorChecked = false }
            setStatus("检测镜像接收端失败：\(error.localizedDescription)")
        }
    }

    // MARK: 自研桥接镜像（com.zhi.bridge，TCP 27183 收 H.264）
    /// 内置桥接 APK 是否已随 IPA 打包（工程资源 XiaozhiTV/Resources/xiaozhi-bridge.apk，
    /// 构建脚本有文件才拷进包；没有时界面明说未内置，不做假按钮）
    var bundledBridgeAPK: URL? {
        Bundle.main.url(forResource: BridgeShared.bundledAPKName,
                        withExtension: BridgeShared.bundledAPKExt)
    }

    func checkBridge() {
        perform("检测桥接") { [weak self] in
            guard let self else { return }
            try await self.ensureConnected()
            await self.checkBridgeInternal()
        }
    }

    private func checkBridgeInternal() async {
        await MainActor.run { self.bridgeChecking = true }
        defer { DispatchQueue.main.async { self.bridgeChecking = false } }
        do {
            let (out, _) = try await shellInternal(
                "pm path \(BridgeShared.bridgePackage) 2>/dev/null; true",
                timeout: 15, ensure: false)
            let installed = out.contains("package:")
            await MainActor.run {
                self.bridgeInstalled = installed
                if self.bridgeStatus.isEmpty {
                    self.bridgeStatus = installed
                        ? "车机已装小智桥接（\(BridgeShared.bridgePackage)）"
                        : "车机还没装小智桥接（\(BridgeShared.bridgePackage)）"
                }
            }
            log("桥接检测：\(installed ? "已装" : "未装")（\(BridgeShared.bridgePackage)）")
        } catch {
            await MainActor.run { self.bridgeInstalled = nil }
            log("桥接检测失败：\(error.localizedDescription)")
        }
    }

    /// 把当前车机 IP + 分辨率设置写进共享配置供广播扩展读，返回是否真写进去
    @discardableResult
    func writeBridgeSharedConfig() -> Bool {
        let ip = CarModel.normalizeIPv4(carIP.isEmpty ? lastIP : carIP)
            ?? BridgeShared.defaultCarIP
        let quality = UserDefaults.standard.object(forKey: "bridgeQuality") as? Int ?? 1
        let ok = BridgeShared.writeConfig(
            .make(carIP: ip, quality: quality))
        log(ok ? "桥接共享配置已写入：\(ip):\(BridgeShared.bridgePort)，\(["流畅720p/4Mbps","高清1080p/8Mbps","极致1080p/15Mbps"][min(2,max(0,quality))])"
               : "桥接共享配置写不进去（App Group 未生效），广播扩展将用默认 \(BridgeShared.defaultCarIP):\(BridgeShared.bridgePort) + 高清1080p")
        return ok
    }

    /// 一键安装内置桥接 APK 并拉起；APK 未内置时明说并给手动路径，不假装
    func installBridge() {
        guard let apk = bundledBridgeAPK else {
            let message = "桥接 APK 未内置到这个 IPA（工程资源 XiaozhiTV/Resources/xiaozhi-bridge.apk 不存在）。"
                + "手动安装：首页「安装 APK」选桥接 APK 文件装到车机，或把 APK 放进工程重新打包后再一键安装"
            DispatchQueue.main.async { self.bridgeStatus = message }
            setStatus(message)
            return
        }
        perform("安装桥接") { [weak self] in
            guard let self else { return }
            try await self.ensureConnected()
            await MainActor.run {
                self.bridgeBusy = true
                self.bridgeStatus = "正在把桥接 APK 推送到车机安装…"
            }
            defer { DispatchQueue.main.async { self.bridgeBusy = false } }
            try await self.installAPKInternal(file: apk, displayName: "小智桥接")
            await self.checkBridgeInternal()
            guard self.bridgeInstalled == true else {
                throw ADBError.message(
                    "桥接 APK 装完但车机查不到 \(BridgeShared.bridgePackage)，看诊断日志")
            }
            try await self.launchBridgeInternal()
        }
    }

    /// 打开车机桥接并写共享配置，之后用户在控制中心/投屏页开始广播
    func launchBridge() {
        perform("打开桥接") { [weak self] in
            guard let self else { return }
            try await self.ensureConnected()
            await self.checkBridgeInternal()
            guard self.bridgeInstalled == true else {
                throw ADBError.message(
                    "车机还没装小智桥接（\(BridgeShared.bridgePackage)），先点「一键安装桥接」")
            }
            await MainActor.run { self.bridgeBusy = true }
            defer { DispatchQueue.main.async { self.bridgeBusy = false } }
            try await self.launchBridgeInternal()
        }
    }

    /// 打开车机音乐接收界面（AirPlay「小智桥接」），之后在音乐 App 里选投
    func openMusicReceiver() {
        perform("打开音乐接收") { [weak self] in
            guard let self else { return }
            try await self.ensureConnected()
            await self.checkBridgeInternal()
            guard self.bridgeInstalled == true else {
                throw ADBError.message("车机还没装小智桥接，先点「一键安装/更新桥接」更新到 v11")
            }
            let cmd = "am start -n \(BridgeShared.bridgePackage)/.MusicActivity"
            let (out, exit) = try await self.shellInternal(cmd, timeout: 15)
            self.log("打开音乐接收 exit=\(exit.map { String($0) } ?? "?") \(out)")
            if out.contains("Error") || out.contains("Exception") || (exit ?? 0) != 0 {
                throw ADBError.message("打开音乐接收失败（桥接可能还是旧版，先「重装/更新桥接」到 v11）：\(out)")
            }
            let rot = await self.fixRotationInternal(reason: "打开音乐接收后")
            let message = "车机音乐接收已打开：iPhone 和车机连同一 WiFi/车机热点，在音乐 App 点 AirPlay 选「小智桥接」，封面歌词上车机、声音走车机喇叭。\(rot)"
            await MainActor.run { self.bridgeStatus = message }
            self.setStatus(message)
        }
    }

    private func launchBridgeInternal() async throws {
        let shared = writeBridgeSharedConfig()
        try await launchPackageInternal(BridgeShared.bridgePackage,
                                        displayName: "小智桥接")
        let rot = await fixRotationInternal(reason: "打开桥接后")
        let ip = CarModel.normalizeIPv4(carIP.isEmpty ? lastIP : carIP)
            ?? BridgeShared.defaultCarIP
        let target = shared ? "\(ip):\(BridgeShared.bridgePort)"
            : "\(BridgeShared.defaultCarIP):\(BridgeShared.bridgePort)（共享配置未生效，扩展用默认固定地址）"
        let message = "小智桥接已在车机打开，等待 \(target) 连接；"
            + "现在点下方「开始广播」或控制中心长按录屏选「小智多屏」开始整屏镜像（带应用声音）。\(rot)"
        await MainActor.run { self.bridgeStatus = message }
        setStatus(message)
    }

    // MARK: 车机画面预览（独立流，不堵按键命令队列）
    func refreshPreview() {
        guard connected else {
            setStatus("还没连接车机，预览不了")
            return
        }
        guard !previewBusy else { return }
        DispatchQueue.main.async { self.previewBusy = true }
        Task {
            defer { DispatchQueue.main.async { self.previewBusy = false } }
            do {
                let data = try await execInternal("screencap -p", timeout: 20)
                guard data.count > 8,
                      data.prefix(4) == Data([0x89, 0x50, 0x4e, 0x47]) else {
                    let preview = String(data: data.prefix(160), encoding: .utf8)
                        ?? "\(data.count) 字节非 PNG"
                    throw ADBError.message("预览返回不是图片：\(preview)")
                }
                await MainActor.run { self.previewData = data }
            } catch {
                setStatus("刷新车机预览失败：\(error.localizedDescription)")
            }
        }
    }

    // MARK: APK 推送安装（sync SEND 到 /data/local/tmp 后 pm install -r）
    func installAPK(file: URL, displayName: String) {
        perform("安装 APK") { [weak self] in
            guard let self else { return }
            try await self.ensureConnected()
            try await self.installAPKInternal(file: file, displayName: displayName)
        }
    }

    /// 推送 + pm install 本体，手动选文件安装与一键安装桥接共用（调用方负责串行队列）
    private func installAPKInternal(file: URL, displayName: String) async throws {
        await MainActor.run {
            self.busy = true
            self.installProgress = 0
            self.installStatus = "准备推送 \(displayName)…"
        }
        defer { DispatchQueue.main.async { self.busy = false } }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size]
            as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { throw ADBError.message("APK 文件读不到或为空") }
        let remote = "/data/local/tmp/xiaozhi-\(Int(Date().timeIntervalSince1970)).apk"
        log("推送 APK \(displayName) \(size) 字节 → \(remote)")
        try await syncSend(file: file, remotePath: remote, total: size)
        await MainActor.run {
            self.installProgress = 1
            self.installStatus = "推送完成，车机安装中…"
        }
        setStatus("APK 已推送到车机，安装中…")
        let (out, exit) = try await shellInternal(
            "pm install -r -d \(remote)", timeout: 240)
        _ = try? await shellInternal("rm -f \(remote)", timeout: 15)
        if out.contains("Success") {
            await MainActor.run { self.installStatus = "安装成功：\(displayName)" }
            setStatus("车机安装成功：\(displayName)")
        } else {
            let detail = out.isEmpty
                ? "车机无返回（exit=\(exit.map { String($0) } ?? "?")），OSN 可能过滤了 install 命令或限制侧载，看诊断日志"
                : out
            await MainActor.run { self.installStatus = "安装失败：\(detail)" }
            throw ADBError.message(detail)
        }
    }

    private func syncSend(file: URL, remotePath: String, total: Int64) async throws {
        let s = try await openStream(service: "sync:", timeout: 15)
        func syncMsg(_ id: String, _ payload: Data) -> Data {
            var d = Data(id.utf8)
            let len = UInt32(payload.count)
            d.append(UInt8(len & 0xff)); d.append(UInt8((len >> 8) & 0xff))
            d.append(UInt8((len >> 16) & 0xff)); d.append(UInt8((len >> 24) & 0xff))
            d.append(payload)
            return d
        }
        // SEND 路径,mode（mode 为十进制 420 = 0644）
        try await streamWrite(s, syncMsg("SEND", Data("\(remotePath),420".utf8)))
        let fh = try FileHandle(forReadingFrom: file)
        defer { try? fh.close() }
        var sent: Int64 = 0
        var lastPercent = -1
        while true {
            let chunk = try fh.read(upToCount: 32 * 1024) ?? Data()
            if chunk.isEmpty { break }
            try await streamWrite(s, syncMsg("DATA", chunk), timeout: 60)
            sent += Int64(chunk.count)
            let percent = total > 0 ? Int(Double(sent) / Double(total) * 100) : 100
            if percent != lastPercent {
                lastPercent = percent
                let p = Double(sent) / Double(max(total, 1))
                await MainActor.run {
                    self.installProgress = p
                    self.installStatus = "推送中 \(percent)%（\(sent / 1024 / 1024)/\(total / 1024 / 1024) MB）"
                }
            }
        }
        var donePayload = Data()
        let mtime = UInt32(Date().timeIntervalSince1970)
        donePayload.append(UInt8(mtime & 0xff)); donePayload.append(UInt8((mtime >> 8) & 0xff))
        donePayload.append(UInt8((mtime >> 16) & 0xff)); donePayload.append(UInt8((mtime >> 24) & 0xff))
        // DONE 的长度字段即 mtime
        var done = Data("DONE".utf8)
        done.append(donePayload)
        try await streamWrite(s, done, timeout: 60)
        // 等 OKAY / FAIL
        let deadline = Date().addingTimeInterval(60)
        while true {
            let buf = q.sync { s.buffer }
            if buf.count >= 8 {
                let id = String(data: buf.prefix(4), encoding: .ascii) ?? ""
                let len = Int(buf[4]) | Int(buf[5]) << 8 | Int(buf[6]) << 16 | Int(buf[7]) << 24
                if id == "OKAY" {
                    closeStream(s)
                    log("sync SEND 完成，车机确认 OKAY")
                    return
                }
                if id == "FAIL" {
                    let msg = buf.count >= 8 + len
                        ? (String(data: buf.subdata(in: 8..<(8 + len)), encoding: .utf8) ?? "")
                        : ""
                    closeStream(s)
                    throw ADBError.message("推送到车机被拒：\(msg.isEmpty ? "FAIL" : msg)")
                }
                closeStream(s)
                throw ADBError.message("sync 返回异常标识 \(id)")
            }
            if q.sync(execute: { s.closed }) {
                throw ADBError.disconnected("推送时车机关闭了 sync 流")
            }
            if Date() > deadline {
                closeStream(s)
                throw ADBError.timeout("等待车机确认推送超时")
            }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
    }

    // MARK: 生命周期（v1.5.6：退后台清理旧连接，回前台自动重连）
    /// 进后台：iOS 会杀 socket，主动 cancel 旧连接并清理握手/stream 状态，
    /// 不留半死连接；记录是否连过与 IP，回前台据此自动重连。
    func appDidEnterBackground() {
        let ip = carIP.isEmpty ? lastIP : carIP
        q.async { [weak self] in
            guard let self else { return }
            self.foregroundReconnectToken += 1
            self.wasConnectedBeforeBackground =
                self.handshakeDone || self.conn != nil
            self.backgroundReconnectIP = ip
            self.connectCancelled = true   // 中断进行中的握手尝试
            self.generation += 1           // 旧连接回调全部失效
            self.conn?.cancel(); self.conn = nil
            self.streams.values.forEach { $0.closed = true }
            self.streams.removeAll()
            self.recvBuffer.removeAll()
            self.handshakeDone = false
            self.handshakeError = nil
            self.handshakeLocked = false
            self.sentSignature = false
            self.sentPublicKey = false
            if self.wasConnectedBeforeBackground, !self.userDisconnected {
                self.log("App 进后台：已主动断开车机旧连接（\(ip)），回前台自动重连")
            }
        }
        if !q.sync(execute: { userDisconnected }) {
            setState(.disconnected)
        }
    }

    /// 回前台：之前连过或有记住的车机 IP 且非用户主动断开时，
    /// 延迟约 0.5 秒用全新连接自动重连（策略 A 优先），不让用户手动点。
    func appDidBecomeActive() {
        refreshPhoneIP()
        if q.sync(execute: { userDisconnected }) { return }
        if connected {
            // 没被系统杀掉（如短暂 inactive）：探活，失败再重连
            perform("连接探活") { [weak self] in
                guard let self else { return }
                do {
                    _ = try await self.shellInternal("true", timeout: 6)
                } catch {
                    self.log("回前台探活失败：\(error.localizedDescription)，尝试重连")
                    self.setState(.disconnected)
                    let raw = self.carIP.isEmpty ? self.lastIP : self.carIP
                    if let ip = Self.normalizeIPv4(raw) {
                        try await self.connectInternal(ip: ip, fixRotationOnConnect: false)
                        await self.refreshInfoInternal()
                    }
                }
            }
            return
        }
        let raw = q.sync { backgroundReconnectIP }
        let candidate = raw.isEmpty ? (carIP.isEmpty ? lastIP : carIP) : raw
        guard let ip = Self.normalizeIPv4(candidate) else { return }
        let wasConnected = q.sync { wasConnectedBeforeBackground }
        guard wasConnected || !lastIP.isEmpty else { return }
        let token = q.sync { () -> Int in
            foregroundReconnectToken += 1
            return foregroundReconnectToken
        }
        setState(.connecting)
        setStatus("回前台自动重连中…")
        perform("回前台自动重连") { [weak self] in
            guard let self else { return }
            try await Task.sleep(nanoseconds: 500_000_000)
            let valid = self.q.sync {
                self.foregroundReconnectToken == token && !self.userDisconnected
            }
            guard valid, !self.connected else { return }
            self.log("回前台自动重连车机 \(ip)（全新连接，策略 A 优先）")
            try await self.connectInternal(ip: ip, fixRotationOnConnect: false)
            await self.refreshInfoInternal()
            self.q.async { self.wasConnectedBeforeBackground = false }
        }
    }
}
