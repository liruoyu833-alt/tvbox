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
    case portClosed(String)
    case authRejected(String)
    case disconnected(String)
    case notConnected
    var errorDescription: String? {
        switch self {
        case .message(let s), .timeout(let s), .portClosed(let s),
             .authRejected(let s), .disconnected(let s):
            return s
        case .notConnected:
            return "还没连接车机"
        }
    }
}

/// 连接状态：明确区分端口未开 / 等待授权 / 授权被拒 / 已连接，不把车机本机 ADB 已连接当手机端已验证
enum CarConnState: Equatable {
    case disconnected
    case connecting
    case waitingAuth
    case connected
    case portClosed
    case authRejected
    case failed(String)

    var label: String {
        switch self {
        case .disconnected: return "未连接"
        case .connecting: return "连接中…"
        case .waitingAuth: return "等待车机授权"
        case .connected: return "已连接"
        case .portClosed: return "5555 未开放"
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
}

/// 车机端镜像接收端（AirPlay/CarPlay），ADB 本身不能镜像 iPhone 画面
struct MirrorReceiver: Identifiable, Equatable {
    var id: String { package }
    let name: String
    let package: String
}

enum CarLinkMode: String, CaseIterable, Identifiable {
    case auto, browser, player
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "自动"
        case .browser: return "浏览器"
        case .player: return "视频播放器"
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

    private let opLock = NSLock()
    private var opChain: Task<Void, Never> = Task {}

    init() {
        carIP = lastIP
        castHistory = UserDefaults.standard.stringArray(forKey: "carCastHistory") ?? []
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
            catch { setStatus("\(label)失败：\(error.localizedDescription)") }
        }
    }

    // MARK: 连接
    func connect(ip rawIP: String) {
        let ip = rawIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ip.isEmpty else { setStatus("先填车机 IP，或扫描局域网"); return }
        perform("连接车机") { [weak self] in
            guard let self else { return }
            try await self.connectInternal(ip: ip)
            await self.refreshInfoInternal()
        }
    }

    func disconnect() {
        q.async { [weak self] in
            guard let self else { return }
            self.generation += 1
            self.conn?.cancel(); self.conn = nil
            self.streams.values.forEach { $0.closed = true }
            self.streams.removeAll()
            self.handshakeDone = false
        }
        setState(.disconnected)
        setStatus("已断开车机连接")
    }

    private func connectInternal(ip: String) async throws {
        if connected, carIP == ip { return }
        // 关旧连接
        let gen: Int = q.sync {
            generation += 1
            conn?.cancel(); conn = nil
            streams.values.forEach { $0.closed = true }
            streams.removeAll()
            recvBuffer.removeAll()
            handshakeDone = false
            handshakeError = nil
            sentSignature = false
            sentPublicKey = false
            connectingIP = ip
            return generation
        }
        DispatchQueue.main.async { self.carIP = ip }
        setState(.connecting)
        setStatus("连接车机 \(ip):5555 …（手机与车机需同一局域网）")
        log("ADB 连接 \(ip):5555")
        // 预生成密钥，失败早暴露
        _ = try ADBKey.privateKey()

        let c = NWConnection(host: NWEndpoint.Host(ip),
                             port: NWEndpoint.Port(rawValue: 5555)!, using: .tcp)
        q.sync { conn = c }
        c.stateUpdateHandler = { [weak self] st in
            guard let self, self.generation == gen else { return }  // 回调在 q 上，不能 q.sync
            switch st {
            case .ready:
                self.log("TCP 已连上 5555，发 CNXN 握手")
                self.sendFrame(cmd: ADBCmd.cnxn, arg0: 0x01000001, arg1: 256 * 1024,
                               payload: Data("host::\0".utf8))
                self.receiveLoop(c, gen: gen)
            case .waiting(let e):
                if self.isRefused(e) {
                    self.failHandshake(ADBError.portClosed(
                        "5555 端口未对外开放（连接被拒）。应用管家显示本机 ADB 已连接，不等于局域网 5555 已开放；确认车机无线 ADB 已开启、IP 没填错、手机与车机同一 WiFi"))
                } else {
                    self.log("连接等待中：\(e.localizedDescription)")
                }
            case .failed(let e):
                if self.isRefused(e) {
                    self.failHandshake(ADBError.portClosed(
                        "5555 端口未对外开放（连接被拒）。确认车机无线 ADB 已开启、IP 没填错、手机与车机同一 WiFi"))
                } else {
                    self.failHandshake(ADBError.disconnected("连接失败：\(e.localizedDescription)"))
                }
            case .cancelled:
                break
            default:
                break
            }
        }
        c.start(queue: q)

        // 等握手：普通阶段 12 秒；进入等待授权后放宽到 75 秒给车机点确认
        let start = Date()
        var authStart: Date?
        while true {
            let (done, err, waiting) = q.sync { (handshakeDone, handshakeError, sentPublicKey) }
            if done { break }
            if let err {
                q.async { c.cancel() }
                throw err
            }
            if waiting, authStart == nil { authStart = Date() }
            let limit: TimeInterval = waiting ? 75 : 12
            let base = waiting ? (authStart ?? start) : start
            if Date().timeIntervalSince(base) > limit {
                q.async { c.cancel() }
                if waiting {
                    setState(.authRejected)
                    throw ADBError.authRejected("等待车机授权超时：车机屏幕没点允许，或授权弹窗没出现。重新连接再试，连接时盯着车机屏幕")
                }
                setState(.portClosed)
                throw ADBError.portClosed("连接超时：5555 没响应。确认车机无线 ADB 已开启、手机与车机同一局域网（家里 WiFi 或手机热点）、IP 正确")
            }
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        UserDefaults.standard.set(ip, forKey: "carLastIP")
        setState(.connected)
        setStatus("已连接车机 \(ip)（ADB 授权通过）")
    }

    private func isRefused(_ e: NWError) -> Bool {
        if case .posix(let code) = e, code == .ECONNREFUSED { return true }
        return e.localizedDescription.contains("refused") || e.localizedDescription.contains("61")
    }

    private func failHandshake(_ error: Error) {
        q.async { [weak self] in
            guard let self, !self.handshakeDone, self.handshakeError == nil else { return }
            self.handshakeError = error
            if let adb = error as? ADBError {
                switch adb {
                case .portClosed: self.setState(.portClosed)
                case .authRejected: self.setState(.authRejected)
                default: self.setState(.failed(error.localizedDescription))
                }
            }
            self.log("握手失败：\(error.localizedDescription)")
        }
    }

    private func connectionLost(_ reason: String) {
        q.async { [weak self] in
            guard let self else { return }
            let wasConnected = self.handshakeDone
            let wasWaiting = self.sentPublicKey && !self.handshakeDone
            self.streams.values.forEach { $0.closed = true }
            self.streams.removeAll()
            self.handshakeDone = false
            if wasWaiting {
                self.failHandshakeLocked(ADBError.authRejected(
                    "授权未通过：车机拒绝了授权或弹窗超时。重新连接，弹窗出现时在车机屏幕点允许"))
            } else if wasConnected {
                self.setState(.disconnected)
                self.setStatus("车机连接已断开（\(reason)），点连接可重连")
            } else if self.handshakeError == nil {
                self.failHandshakeLocked(ADBError.disconnected("连接中断：\(reason)"))
            }
        }
    }
    private func failHandshakeLocked(_ error: Error) {
        // 已在 q 上
        guard !handshakeDone, handshakeError == nil else { return }
        handshakeError = error
        if let adb = error as? ADBError {
            switch adb {
            case .portClosed: setState(.portClosed)
            case .authRejected: setState(.authRejected)
            default: setState(.failed(error.localizedDescription))
            }
        }
        log("握手失败：\(error.localizedDescription)")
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
        q.async { [weak self] in
            self?.conn?.send(content: frame, completion: .contentProcessed { _ in })
        }
    }

    private func receiveLoop(_ c: NWConnection, gen: Int) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 262144) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            // 回调在 q 上
            guard self.generation == gen else { return }
            if let data, !data.isEmpty {
                self.recvBuffer.append(data)
                self.parseFrames()
            }
            if let error {
                self.connectionLost(error.localizedDescription)
                return
            }
            if isComplete {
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
            let cmd = u32(0), arg0 = u32(4), arg1 = u32(8)
            let len = Int(u32(12)), checksum = u32(16), magic = u32(20)
            guard magic == (cmd ^ 0xffff_ffff), len >= 0, len <= 16 * 1024 * 1024 else {
                log("ADB 帧头异常，断开连接")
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
                log("ADB 帧校验失败，断开连接")
                conn?.cancel()
                connectionLost("协议校验失败")
                return
            }
            handleFrame(cmd: cmd, arg0: arg0, arg1: arg1, payload: payload)
        }
    }

    private func handleFrame(cmd: UInt32, arg0: UInt32, arg1: UInt32, payload: Data) {
        // 在 q 上调用
        switch cmd {
        case ADBCmd.cnxn:
            serverMaxPayload = max(4096, min(Int(arg1), 256 * 1024))
            let banner = String(data: payload, encoding: .utf8) ?? ""
            log("CNXN 握手成功，车机 banner：\(banner.prefix(120))，maxPayload=\(serverMaxPayload)")
            handshakeDone = true
        case ADBCmd.auth:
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
                failHandshakeLocked(ADBError.disconnected("车机在握手阶段关闭了连接"))
            }
        default:
            log("收到未知 ADB 命令 0x\(String(cmd, radix: 16))")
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
        let ip = carIP.isEmpty ? lastIP : carIP
        guard !ip.isEmpty else { throw ADBError.notConnected }
        try await connectInternal(ip: ip)
    }

    /// shell 命令，返回 (输出, 退出码)
    @discardableResult
    private func shellInternal(_ cmd: String, timeout: TimeInterval = 20) async throws -> (String, Int?) {
        try await ensureConnected()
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
            await detectMirrorInternal()
        } catch {
            setStatus("读取车机信息失败：\(error.localizedDescription)")
        }
    }

    // MARK: 扫描 5555
    func scan() {
        guard !scanning else { return }
        guard let myIP = localWiFiIP() else {
            setStatus("拿不到手机 WiFi IP，确认手机连着家里 WiFi 或开着热点")
            return
        }
        let base = myIP.split(separator: ".").dropLast().joined(separator: ".")
        DispatchQueue.main.async { self.scanning = true; self.found = [] }
        setStatus("扫描 \(base).0/24 的 5555 端口…")
        Task {
            var hits: [String] = []
            let ips = (1...254).map { "\(base).\($0)" }.filter { $0 != myIP }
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
                let sorted = hits.sorted { (Int($0.split(separator: ".").last ?? "0") ?? 0)
                    < (Int($1.split(separator: ".").last ?? "0") ?? 0) }
                await MainActor.run { self.found = sorted.map { FoundCar(ip: $0) } }
            }
            await MainActor.run { self.scanning = false }
            if hits.isEmpty {
                setStatus("没扫到开放 5555 的设备：确认车机无线 ADB 已开启、手机与车机同一局域网")
            } else {
                setStatus("扫到 \(hits.count) 台开放 5555 的设备，点选连接（未验证是否为车机）")
            }
        }
    }

    private static func probe5555(_ ip: String) async -> Bool {
        await withCheckedContinuation { cont in
            let c = NWConnection(host: NWEndpoint.Host(ip),
                                 port: NWEndpoint.Port(rawValue: 5555)!, using: .tcp)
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

    // MARK: 应用管理
    func loadApps() {
        perform("读取应用列表") { [weak self] in
            guard let self else { return }
            await MainActor.run { self.appsLoading = true }
            defer { DispatchQueue.main.async { self.appsLoading = false } }
            let out = try await self.shellOK("pm list packages -f", timeout: 30)
            var list: [CarApp] = []
            for line in out.split(separator: "\n") {
                // package:/data/app/xxx/base.apk=com.example
                guard line.hasPrefix("package:") else { continue }
                let body = line.dropFirst("package:".count)
                guard let eq = body.lastIndex(of: "=") else { continue }
                let path = String(body[..<eq])
                let pkg = String(body[body.index(after: eq)...])
                    .trimmingCharacters(in: .whitespaces)
                guard !pkg.isEmpty else { continue }
                let isSystem = path.hasPrefix("/system") || path.hasPrefix("/vendor")
                    || path.hasPrefix("/product") || path.hasPrefix("/apex")
                    || path.hasPrefix("/oem") || path.hasPrefix("/odm")
                list.append(CarApp(package: pkg, isSystem: isSystem))
            }
            list.sort {
                if $0.isSystem != $1.isSystem { return !$0.isSystem }
                return $0.package < $1.package
            }
            await MainActor.run { self.apps = list }
            self.setStatus("读到 \(list.count) 个车机应用（第三方 \(list.filter { !$0.isSystem }.count) 个）")
        }
    }

    func openApp(_ app: CarApp) {
        perform("打开应用") { [weak self] in
            guard let self else { return }
            let out = try await self.shellInternal(
                "monkey -p \(app.package) -c android.intent.category.LAUNCHER 1",
                timeout: 20).0
            if out.contains("Events injected: 1") || out.contains("events injected") {
                self.setStatus("已在车机打开 \(app.package)")
            } else {
                throw ADBError.message(out.isEmpty
                    ? "车机没返回打开结果，可能没有可启动界面" : out)
            }
        }
    }
    func forceStop(_ app: CarApp) {
        perform("强停应用") { [weak self] in
            guard let self else { return }
            _ = try await self.shellOK("am force-stop \(app.package)", timeout: 15)
            self.setStatus("已强停 \(app.package)")
        }
    }
    func clearCache(_ app: CarApp) {
        perform("清缓存") { [weak self] in
            guard let self else { return }
            let (out, exit) = try await self.shellInternal(
                "pm clear --cache-only \(app.package)", timeout: 20)
            if out.contains("Success") {
                self.setStatus("已清 \(app.package) 缓存")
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
                self.setStatus("已清 \(app.package) 数据")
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
                self.setStatus("已卸载 \(app.package)")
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

    /// 视频链接投屏：ADB am start VIEW 打开，命令结果进诊断，不假装已播放
    func openLink(_ url: String, mode: CarLinkMode = .auto) {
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
            case .auto:
                return "am start -a android.intent.action.VIEW -d '\(escaped)'"
            case .browser:
                return "am start -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d '\(escaped)'"
            case .player:
                return "am start -a android.intent.action.VIEW -d '\(escaped)' -t '\(mime)'"
            }
        }()
        perform("视频链接投屏") { [weak self] in
            guard let self else { return }
            let (out, exit) = try await self.shellInternal(cmd, timeout: 15)
            self.log("投屏命令（\(mode.title)）exit=\(exit.map { String($0) } ?? "?") 返回：\(out)")
            if out.contains("Error") || out.contains("Exception")
                || out.contains("No Activity found") || (exit ?? 0) != 0 {
                throw ADBError.message(out.isEmpty
                    ? "车机拒绝打开链接（exit=\(exit ?? -1)），换打开方式再试" : out)
            }
            await MainActor.run {
                self.castHistory.removeAll { $0 == u }
                self.castHistory.insert(u, at: 0)
                if self.castHistory.count > 20 {
                    self.castHistory = Array(self.castHistory.prefix(20))
                }
                UserDefaults.standard.set(self.castHistory, forKey: "carCastHistory")
            }
            self.setStatus("已把链接发到车机（\(mode.title)），看车机屏幕确认是否开始播放")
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
        MirrorReceiver(name: "OsnPlay", package: "com.sinyee.babybus.story"),
        MirrorReceiver(name: "OsnPlay", package: "com.shihab.osnplay"),
        MirrorReceiver(name: "DiPlay", package: "com.shilapi.xcertplay"),
        MirrorReceiver(name: "DiPlay", package: "com.shihab.diplay"),
        MirrorReceiver(name: "LynkCo-Link", package: "com.kugou.android.auto"),
        MirrorReceiver(name: "CoPlay", package: "run.jianyun.coplay")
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

    func launchReceiver(_ receiver: MirrorReceiver) {
        perform("拉起镜像接收端") { [weak self] in
            guard let self else { return }
            let out = try await self.shellInternal(
                "monkey -p \(receiver.package) -c android.intent.category.LAUNCHER 1",
                timeout: 20).0
            self.log("拉起接收端 \(receiver.package) 返回：\(out.prefix(200))")
            if out.contains("Events injected: 1") || out.contains("events injected") {
                self.setStatus("已把 \(receiver.name) 拉到车机前台，现在在 iPhone 控制中心选屏幕镜像 / CarPlay")
            } else {
                throw ADBError.message(out.isEmpty
                    ? "车机没返回拉起结果，看车机屏幕确认" : out)
            }
        }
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
            self.log("推送 APK \(displayName) \(size) 字节 → \(remote)")
            try await self.syncSend(file: file, remotePath: remote, total: size)
            await MainActor.run {
                self.installProgress = 1
                self.installStatus = "推送完成，车机安装中…"
            }
            self.setStatus("APK 已推送到车机，安装中…")
            let (out, exit) = try await self.shellInternal(
                "pm install -r -d \(remote)", timeout: 240)
            _ = try? await self.shellInternal("rm -f \(remote)", timeout: 15)
            if out.contains("Success") {
                await MainActor.run { self.installStatus = "安装成功：\(displayName)" }
                self.setStatus("车机安装成功：\(displayName)")
            } else {
                let detail = out.isEmpty
                    ? "车机无返回（exit=\(exit.map { String($0) } ?? "?")），OSN 可能过滤了 install 命令或限制侧载，看诊断日志"
                    : out
                await MainActor.run { self.installStatus = "安装失败：\(detail)" }
                throw ADBError.message(detail)
            }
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

    // MARK: 生命周期
    func appDidBecomeActive() {
        guard connected else { return }
        perform("连接探活") { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.shellInternal("true", timeout: 6)
            } catch {
                self.log("回前台探活失败：\(error.localizedDescription)，尝试重连")
                self.setState(.disconnected)
                let ip = self.carIP.isEmpty ? self.lastIP : self.carIP
                if !ip.isEmpty {
                    try await self.connectInternal(ip: ip)
                    await self.refreshInfoInternal()
                }
            }
        }
    }
}
