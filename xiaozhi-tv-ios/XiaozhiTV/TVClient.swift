import Foundation
import Combine
import Network
import CommonCrypto
import CryptoKit
import UIKit
import AVFoundation

// MARK: - AES (T-Cast 算法1)
enum TVCrypto {
    static let key: [UInt8] = Array("tnscreentnscreen".utf8)
    static let iv: [UInt8] = [0x12,0x34,0x56,0x78,0x90,0xAB,0xCD,0xEF,0x12,0x34,0x56,0x78,0x90,0xAB,0xCD,0xEF]
    static func crypt(_ data: Data, encrypt: Bool) -> Data? {
        let op = CCOperation(encrypt ? kCCEncrypt : kCCDecrypt)
        var out = [UInt8](repeating: 0, count: data.count + kCCBlockSizeAES128)
        var outLen = 0
        let status = data.withUnsafeBytes { (inPtr: UnsafeRawBufferPointer) -> CCCryptorStatus in
            CCCrypt(op, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                    key, kCCKeySizeAES128, iv,
                    inPtr.baseAddress, data.count,
                    &out, out.count, &outLen)
        }
        guard status == kCCSuccess else { return nil }
        return Data(out.prefix(outLen))
    }
    static func encrypt(_ text: String) -> Data? { crypt(Data(text.utf8), encrypt: true) }
    static func decrypt(_ data: Data) -> String? {
        guard let d = crypt(data, encrypt: false) else { return nil }
        return String(data: d, encoding: .utf8)
    }
    #if DEBUG
    static func selfCheck() -> Bool {
        encrypt("149>>20")?.map { String(format: "%02x", $0) }.joined() == "473d4f5e84ac1eb069f46e58e372f0d6"
    }
    #endif
}

// MARK: - 本机 IP
func localWiFiIP() -> String? {
    var addr: String?
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
    defer { freeifaddrs(ifaddr) }
    var ptr: UnsafeMutablePointer<ifaddrs>? = first
    while let p = ptr {
        let iface = p.pointee
        if iface.ifa_addr.pointee.sa_family == UInt8(AF_INET),
           String(cString: iface.ifa_name) == "en0" {
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(iface.ifa_addr, socklen_t(iface.ifa_addr.pointee.sa_len),
                           &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                addr = String(cString: host)
            }
        }
        ptr = iface.ifa_next
    }
    return addr
}

struct FoundTV: Identifiable, Equatable {
    var id: String { ip }
    let ip: String
    let model: String
}

struct TVApp: Identifiable, Equatable {
    var id: String { package }
    let package: String
    let name: String
    let iconURL: String
    let versionName: String
    let isSystem: Bool
}

// MARK: - 本地投屏 HTTP 服务（支持 Range）
final class MediaServer {
    private var listener: NWListener?
    private(set) var port: UInt16 = 0
    private var files: [String: URL] = [:]
    private let queue = DispatchQueue(label: "media.server")
    var onLog: ((String) -> Void)?

    func startIfNeeded(completion: @escaping (Bool) -> Void) {
        if listener != nil, port != 0 { completion(true); return }
        do {
            let l = try NWListener(using: .tcp)
            listener = l
            l.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    switch state {
                    case .ready:
                        self?.port = l.port?.rawValue ?? 0
                        self?.onLog?("投屏服务已启动，端口 \(self?.port ?? 0)")
                        completion(self?.port != 0)
                    case .failed(let e):
                        self?.onLog?("投屏服务启动失败：\(e)")
                        self?.listener = nil
                        completion(false)
                    default: break
                    }
                }
            }
            l.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
            l.start(queue: queue)
        } catch {
            onLog?("投屏服务创建失败：\(error)")
            completion(false)
        }
    }

    /// 把文件登记到服务，返回给电视的 URL
    func serve(file: URL, completion: @escaping (String?) -> Void) {
        startIfNeeded { [weak self] ok in
            guard let self, ok, let ip = localWiFiIP() else { completion(nil); return }
            let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let ext = file.pathExtension.isEmpty ? "bin" : file.pathExtension.lowercased()
            let name = "\(token).\(ext)"
            self.queue.async { self.files[name] = file }
            completion("http://\(ip):\(self.port)/media/\(name)")
        }
    }

    private func contentType(_ ext: String) -> String {
        switch ext.lowercased() {
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        case "mkv": return "video/x-matroska"
        case "avi": return "video/x-msvideo"
        case "mp3": return "audio/mpeg"
        case "m4a", "aac": return "audio/mp4"
        case "flac": return "audio/flac"
        case "wav": return "audio/wav"
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "pdf": return "application/pdf"
        case "apk": return "application/vnd.android.package-archive"
        case "txt": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        var buffer = Data()
        func recv() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
                guard let self else { conn.cancel(); return }
                if let data { buffer.append(data) }
                if buffer.range(of: Data("\r\n\r\n".utf8)) != nil {
                    self.respond(conn, request: buffer)
                } else if isComplete || error != nil || buffer.count > 131072 {
                    conn.cancel()
                } else { recv() }
            }
        }
        recv()
    }

    private func respond(_ conn: NWConnection, request: Data) {
        let text = String(data: request, encoding: .utf8) ?? ""
        let lines = text.components(separatedBy: "\r\n")
        let parts = lines.first?.components(separatedBy: " ") ?? []
        let method = parts.first ?? "?"
        let path = parts.dropFirst().first ?? ""
        let rangeLine = lines.first { $0.lowercased().hasPrefix("range:") } ?? ""
        DispatchQueue.main.async { [weak self] in
            self?.onLog?("HTTP 请求 \(method) \(path)\(rangeLine.isEmpty ? "" : " \(rangeLine)")")
        }
        let name = (path as NSString).lastPathComponent
        guard let file = files[name],
              let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else {
            let body = Data("not found".utf8)
            let head = "HTTP/1.1 404 Not Found\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            conn.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in conn.cancel() })
            return
        }
        var start: Int64 = 0
        var end: Int64 = size - 1
        var isRange = false
        for line in lines where line.lowercased().hasPrefix("range:") {
            // Range: bytes=start-end
            let v = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            if v.hasPrefix("bytes=") {
                let parts = v.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
                if parts.count == 2 {
                    if let s = Int64(parts[0]) { start = s; isRange = true }
                    if let e = Int64(parts[1]) { end = min(e, size - 1) }
                    if parts[0].isEmpty, let suffix = Int64(parts[1]) { // bytes=-N
                        start = max(0, size - suffix); end = size - 1; isRange = true
                    }
                }
            }
        }
        if start > end || start >= size {
            let head = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(size)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            conn.send(content: Data(head.utf8), completion: .contentProcessed { _ in conn.cancel() })
            return
        }
        let length = end - start + 1
        if method == "HEAD" {
            var h = "HTTP/1.1 200 OK\r\n"
            h += "Content-Type: \(contentType(file.pathExtension))\r\n"
            h += "Content-Length: \(size)\r\nAccept-Ranges: bytes\r\nConnection: close\r\n\r\n"
            conn.send(content: Data(h.utf8), completion: .contentProcessed { _ in conn.cancel() })
            return
        }
        var head = isRange ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n"
        head += "Content-Type: \(contentType(file.pathExtension))\r\n"
        head += "Content-Length: \(length)\r\n"
        head += "Accept-Ranges: bytes\r\n"
        if isRange { head += "Content-Range: bytes \(start)-\(end)/\(size)\r\n" }
        head += "Connection: close\r\n\r\n"
        DispatchQueue.main.async { [weak self] in self?.onLog?("电视下载 \(name) \(isRange ? "Range \(start)-\(end)" : "全量")/\(size)") }
        guard let fh = try? FileHandle(forReadingFrom: file) else { conn.cancel(); return }
        try? fh.seek(toOffset: UInt64(start))
        var remaining = length
        func sendChunk(first: Data?) {
            var chunk = first ?? Data()
            if remaining > 0 {
                let toRead = Int(min(Int64(262144), remaining))
                if let d = try? fh.read(upToCount: toRead), !d.isEmpty {
                    chunk.append(d); remaining -= Int64(d.count)
                } else { remaining = 0 }
            }
            if chunk.isEmpty { try? fh.close(); conn.cancel(); return }
            conn.send(content: chunk, completion: .contentProcessed { error in
                if error != nil || remaining <= 0 { try? fh.close(); conn.cancel() }
                else { sendChunk(first: nil) }
            })
        }
        sendChunk(first: Data(head.utf8))
    }
}


// MARK: - 投屏后台保活（静音音频）
// T-Cast 会话靠 150 心跳保活，iOS 进后台会挂起 Timer/socket，电视随即断播。
// 链接本身是直推 URL 给电视独立播放（无手机代理），只要会话不断即可切后台玩手机。
// 用 audio 后台模式循环播放极低音量静音，让进程在后台继续发心跳；mixWithOthers 不打断用户音乐。
final class CastKeepAlive {
    static let shared = CastKeepAlive()
    private var player: AVAudioPlayer?
    private(set) var running = false
    func start(log: (String) -> Void) {
        guard !running else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if player == nil {
                player = try AVAudioPlayer(data: Self.silentWAV())
                player?.numberOfLoops = -1
                player?.volume = 0.01
                player?.prepareToPlay()
            }
            if player?.play() == true {
                running = true
                log("投屏后台保活已开启（静音音频循环，心跳继续发；耗电很低）")
            } else {
                log("投屏后台保活启动失败：播放器没播起来，切后台电视可能断播")
            }
        } catch {
            log("投屏后台保活启动失败：\(error.localizedDescription)，切后台电视可能断播")
        }
    }
    func stop() {
        player?.stop(); running = false
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }
    /// 1 秒 8kHz 16bit 单声道近静音 WAV（振幅极低，听不见）
    private static func silentWAV() -> Data {
        let rate = 8000, samples = rate
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(Data("RIFF".utf8)); u32(UInt32(36 + samples * 2)); d.append(Data("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append(Data("data".utf8)); u32(UInt32(samples * 2))
        for i in 0..<samples {
            let v = Int16(8.0 * sin(2.0 * Double.pi * 20.0 * Double(i) / Double(rate)))
            var x = v.littleEndian; d.append(Data(bytes: &x, count: 2))
        }
        return d
    }
}

// MARK: - 电视模型 / T-Cast 客户端
final class TVModel: ObservableObject {
    @Published var connected = false
    @Published var connecting = false
    @Published var scanning = false
    @Published var found: [FoundTV] = []
    @Published var tvIP = ""
    @Published var model = ""
    @Published var firmware = ""
    @Published var version = ""
    @Published var macMasked = ""
    @Published var serialMasked = ""
    @Published var algo = -1
    @Published var volume: Double = 20
    @Published var muted = false
    @Published var apps: [TVApp] = []
    @Published var appsLoading = false
    @Published var storageText = ""
    @Published var screenshotURL: String?
    @Published var screenshotTick = 0
    @Published var historyText = ""
    @Published var historyTick = 0
    @Published var installStatus = ""
    @Published var installReply = ""   // 电视 223 INSTALL/PROGRESS 回复原文
    @Published var playDuration: Double = 0   // 秒
    @Published var playPosition: Double = 0   // 秒
    @Published var playState = ""
    @Published var hasCast = false
    @Published var castHistory: [String] = []   // 标题\t直链（CastHistoryCodec）
    @Published var status = ""
    @Published var diag: [String] = []
    @Published var shortcutPickLabel: String?   // 自动匹配失败 → UI 弹手动选应用页

    let media = MediaServer()
    private var conn: NWConnection?
    private var buffer = Data()
    private var encrypted = false
    private var handshaked = false
    private var macFull = ""
    private var heartbeat: Timer?
    private var lastSent = Date.distantPast
    private var scanQueue: [String] = []
    private var scanActive = 0
    private var scanConns: [String: NWConnection] = [:]
    private var installSentAt: Date?
    private var installReplied = false
    private var pendingOpen: (label: String, package: String, at: Date)?
    private var openFallbacks: [String] = []          // OPEN 无回复时逐个试的候选包名
    private var pendingShortcut: (label: String, keywords: [String], packageKeywords: [String], candidates: [String])?
    private var openExhausted: (() -> Void)?     // OPEN 全部无回复后的兜底（弹手动选择）
    private var appsSilent = false                    // 连接后自动拉列表不刷状态行
    private var lastReceived = Date.distantPast
    private var userDisconnected = false              // 用户手动断开：回前台不自动重连
    private var backgroundedAt: Date?
    private var reconnecting = false
    private var probeToken = 0

    var clientId: String {
        if let v = UserDefaults.standard.string(forKey: "tvClientId") { return v }
        let v = UUID().uuidString
        UserDefaults.standard.set(v, forKey: "tvClientId")
        return v
    }
    var lastIP: String { UserDefaults.standard.string(forKey: "tvLastIP") ?? "" }

    init() {
        UserDefaults.standard.register(defaults: ["castKeepAlive": true])
        castHistory = UserDefaults.standard.stringArray(forKey: "tvCastHistory") ?? []
        media.onLog = { [weak self] s in self?.log(s) }
        #if DEBUG
        log("AES 自检：\(TVCrypto.selfCheck() ? "通过" : "失败")")
        #endif
        if !lastIP.isEmpty {
            log("尝试自动重连上次电视 \(lastIP)")
            connect(ip: lastIP)
        }
    }

    func log(_ s: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        let line = "\(f.string(from: Date())) \(s)"
        DispatchQueue.main.async {
            self.diag.append(line)
            if self.diag.count > 300 { self.diag.removeFirst(self.diag.count - 300) }
        }
    }
    func setStatus(_ s: String) { DispatchQueue.main.async { self.status = s }; log(s) }

    @discardableResult
    func require() -> Bool {
        if connected { return true }
        setStatus("还没连接电视，先在首页点设备卡搜索连接")
        return false
    }

    var keepAliveEnabled: Bool { UserDefaults.standard.bool(forKey: "castKeepAlive") }
    func startKeepAliveIfNeeded() {
        if keepAliveEnabled { CastKeepAlive.shared.start { [weak self] in self?.log($0) } }
    }
    /// 用户点停止投屏：发 129 并关保活
    func stopCast() {
        send("129>>"); hasCast = false; CastKeepAlive.shared.stop()
        log("已停止投屏，后台保活关闭")
    }

    // MARK: 连接
    func connect(ip: String) {
        let ip = ip.trimmingCharacters(in: .whitespaces)
        guard !ip.isEmpty else { setStatus("IP 为空"); return }
        userDisconnected = false
        disconnect(silent: true)
        connecting = true
        tvIP = ip
        log("连接 \(ip):6553 …")
        let c = NWConnection(host: NWEndpoint.Host(ip), port: NWEndpoint.Port(rawValue: 6553)!, using: .tcp)
        conn = c
        buffer = Data(); encrypted = false; handshaked = false
        c.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                guard let self, self.conn === c else { return }
                switch state {
                case .ready:
                    self.log("TCP 已连上，发 159 握手")
                    self.sendRaw("159>>小智多屏>>1>>\(self.clientId)>>1", forcePlain: true)
                    self.receiveLoop(c)
                case .failed(let e):
                    self.connecting = false; self.connected = false; self.handshaked = false
                    self.heartbeat?.invalidate(); self.heartbeat = nil
                    self.setStatus("连接失败：\(e)（确认电视开机、同一 WiFi，可点设备卡手动重试）")
                case .cancelled:
                    self.connecting = false; self.handshaked = false
                    self.heartbeat?.invalidate(); self.heartbeat = nil
                    if self.connected { self.setStatus("连接已断开") }
                    self.connected = false
                default: break
                }
            }
        }
        c.start(queue: .global(qos: .userInitiated))
        // 连接超时兜底
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.conn === c, !self.handshaked else { return }
            self.setStatus("连接超时：\(ip) 没回应握手，确认 IP 和电视开机")
            c.cancel()
        }
    }

    func disconnect(silent: Bool = false) {
        heartbeat?.invalidate(); heartbeat = nil
        conn?.cancel(); conn = nil
        connected = false; connecting = false; handshaked = false
        pendingOpen = nil; openFallbacks = []; pendingShortcut = nil
        if !silent {
            userDisconnected = true   // 手动断开：回前台不要自动重连
            hasCast = false; CastKeepAlive.shared.stop()
            setStatus("已断开")
        }
    }

    // MARK: 前后台与自动重连
    func appDidEnterBackground() {
        backgroundedAt = Date()
        // 进后台绝不发 stop/disconnect；投屏中靠静音音频保活继续发心跳，
        // 电视独立播直推 URL，用户可随便玩手机
        if hasCast { startKeepAliveIfNeeded() }
        log("App 进后台（不断开连接\(hasCast ? "，投屏保活中" : "")，回前台探活/重连）")
    }

    func appDidBecomeActive() {
        guard !userDisconnected else { return }
        let ip = !tvIP.isEmpty ? tvIP : lastIP
        guard !ip.isEmpty, !connecting else { return }
        let bgSecs = backgroundedAt.map { Date().timeIntervalSince($0) } ?? 0
        backgroundedAt = nil
        if connected, conn != nil,
           Date().timeIntervalSince(lastReceived) < 15 {
            // 保活成功时后台再久连接也新鲜：只探活，绝不重建连接打断电视播放
            _ = bgSecs
            // 短暂切后台：先探活，3秒没回音再重建连接
            startHeartbeat()
            probeToken += 1
            let token = probeToken
            let probeAt = Date()
            log("回前台探活：发 136 查音量")
            sendRaw("136>>"); sendRaw("140>>")
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.probeToken == token, !self.userDisconnected,
                      !self.connecting else { return }
                if self.lastReceived < probeAt {
                    self.log("探活无回复，连接已失效，重建 socket 重连")
                    self.reconnect(ip: ip)
                }
            }
        } else {
            // 长时间后台/心跳超时/已断：直接重建 socket、重走 159 握手
            reconnect(ip: ip)
        }
    }

    private func reconnect(ip: String) {
        guard !connecting else { return }
        reconnecting = true
        setStatus("回到前台，正在重新连接电视 \(ip)…")
        connect(ip: ip)   // 内部先静默断旧连接，再新建 socket 发 159 握手
    }

    private func receiveLoop(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 262144) { [weak self] data, _, isComplete, error in
            DispatchQueue.main.async {
                guard let self, self.conn === c else { return }
                if let data, !data.isEmpty {
                    self.buffer.append(data)
                    self.parseFrames()
                }
                if isComplete || error != nil {
                    if self.connected { self.setStatus("电视断开了连接\(error.map { "：\($0)" } ?? "")") }
                    self.connected = false; self.connecting = false; self.handshaked = false
                    self.heartbeat?.invalidate(); self.heartbeat = nil
                    return
                }
                self.receiveLoop(c)
            }
        }
    }

    private func parseFrames() {
        while buffer.count >= 4 {
            let len = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard len >= 0, len < 10_000_000 else {
                log("帧长度异常 \(len)，清空缓冲"); buffer = Data(); return
            }
            guard buffer.count >= 4 + len else { return }
            let payload = buffer.subdata(in: 4..<(4 + len))
            buffer.removeSubrange(0..<(4 + len))
            handlePayload(payload)
        }
    }

    private func handlePayload(_ payload: Data) {
        var text: String?
        if encrypted {
            text = TVCrypto.decrypt(payload)
            if text == nil {
                text = String(data: payload, encoding: .utf8)
                log("解密失败，按明文尝试解析：\(String((text ?? "").prefix(60)))")
            }
        } else {
            text = String(data: payload, encoding: .utf8)
        }
        guard let msg = text, !msg.isEmpty else { log("收到无法解析的帧 \(payload.count) 字节"); return }
        handleMessage(msg)
    }

    // MARK: 发送
    func sendRaw(_ text: String, forcePlain: Bool = false) {
        guard let c = conn else { log("未连接，命令未发出：\(String(text.prefix(40)))"); return }
        let payload: Data
        if encrypted && !forcePlain {
            guard let enc = TVCrypto.encrypt(text) else { setStatus("加密失败，命令未发出"); return }
            payload = enc
        } else {
            payload = Data(text.utf8)
        }
        var frame = Data()
        let len = payload.count
        frame.append(UInt8((len >> 24) & 0xFF)); frame.append(UInt8((len >> 16) & 0xFF))
        frame.append(UInt8((len >> 8) & 0xFF)); frame.append(UInt8(len & 0xFF))
        frame.append(payload)
        lastSent = Date()
        if !text.hasPrefix("150") { log("→ \(String(text.prefix(120)))") }
        c.send(content: frame, completion: .contentProcessed { [weak self] error in
            if let error { self?.setStatus("发送失败：\(error)") }
        })
    }
    func send(_ text: String) {
        guard require() else { return }
        sendRaw(text)
    }
    func key(_ code: Int) { send("149>>\(code)") }

    private func startHeartbeat() {
        heartbeat?.invalidate()
        heartbeat = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, self.connected else { return }
            if Date().timeIntervalSince(self.lastSent) >= 4.5 { self.sendRaw("150>>") }
        }
        RunLoop.main.add(heartbeat!, forMode: .common)
    }

    // MARK: 消息处理
    private func mask(_ s: String) -> String {
        guard s.count > 6 else { return s.isEmpty ? "" : "***" }
        return "\(s.prefix(3))***\(s.suffix(3))"
    }

    private func handleMessage(_ msg: String) {
        lastReceived = Date()
        let fields = msg.components(separatedBy: ">>")
        let cmd = fields.first ?? ""
        if cmd != "150" { log("← \(String(msg.prefix(160)))") }
        switch cmd {
        case "159":
            // 1型号 2版本 3固件 5MAC 6算法 12序列号
            func f(_ i: Int) -> String { fields.indices.contains(i) ? fields[i] : "" }
            model = f(1); version = f(2); firmware = f(3)
            macFull = f(5); macMasked = mask(f(5)); serialMasked = mask(f(12))
            algo = Int(f(6)) ?? 0
            encrypted = (algo == 1)
            handshaked = true; connected = true; connecting = false
            UserDefaults.standard.set(tvIP, forKey: "tvLastIP")
            if !macFull.isEmpty { UserDefaults.standard.set(macFull, forKey: "tvMAC") }
            setStatus("\(reconnecting ? "已重新连接" : "已连接") \(model.isEmpty ? tvIP : model)（算法\(algo)\(encrypted ? " AES" : " 明文")）")
            reconnecting = false
            startHeartbeat()
            sendRaw("136>>"); sendRaw("140>>"); sendRaw("239>>1")
            loadApps(silent: true)   // 缓存应用列表，网络/设置/U盘等按钮按名匹配包名
        case "130":
            if fields.count > 1, let v = Double(fields[1]) { volume = v }
        case "131":
            if fields.count > 1 { muted = (fields[1] == "true") }
        case "145":
            if fields.count > 1 { playState = fields[1] }
        case "146":
            if fields.count > 1, let v = Double(fields[1]) { playDuration = v / 1000 }
        case "147":
            if fields.count > 1, let v = Double(fields[1]) { playPosition = v / 1000 }
        case "223":
            handle223(msg, fields)
        case "225":
            let st = fields.count > 1 ? fields[1] : ""
            if st == "0", fields.count > 2, !fields[2].isEmpty {
                screenshotURL = fields[2]; screenshotTick += 1
                setStatus("截屏成功")
            } else {
                let why = ["1": "截屏失败", "2": "电视不支持截屏", "4": "电视不支持截屏", "3": "电视存储空间不足"][st] ?? "截屏返回状态 \(st)"
                setStatus(why)
            }
        case "239":
            if fields.count > 3 {
                storageText = "总 \(fmtBytes(fields[2])) · 可用 \(fmtBytes(fields[3]))"
            }
        case "246":
            let json = fields.dropFirst(2).joined(separator: ">>")
            historyText = prettyHistory(json.isEmpty ? (fields.count > 1 ? fields[1] : "") : json)
            historyTick += 1
        case "247":
            setStatus(fields.count > 1 && fields[1] == "1" ? "深度清理完成" : "深度清理返回：\(fields.dropFirst().joined(separator: " "))")
            sendRaw("239>>1")
        default:
            break
        }
    }

    private func fmtBytes(_ s: String) -> String {
        guard let v = Double(s) else { return s }
        if v > 1_000_000_000 { return String(format: "%.1fGB", v / 1_073_741_824) }
        if v > 1_000_000 { return String(format: "%.0fMB", v / 1_048_576) }
        return s
    }

    private func prettyHistory(_ raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else {
            return raw.isEmpty ? "电视没返回历史记录" : String(raw.prefix(2000))
        }
        var lines: [String] = []
        func walk(_ o: Any) {
            if let arr = o as? [Any] { arr.forEach(walk) }
            else if let dict = o as? [String: Any] {
                let title = (dict["title"] ?? dict["name"] ?? dict["appName"] ?? dict["packageName"]) as? String
                if let title { lines.append(title) } else { dict.values.forEach(walk) }
            }
        }
        walk(obj)
        return lines.isEmpty ? String(raw.prefix(2000)) : lines.joined(separator: "\n")
    }

    private func handle223(_ msg: String, _ fields: [String]) {
        guard fields.count > 1 else { return }
        switch fields[1] {
        case "GET":
            appsLoading = false
            let prefix = "223>>GET>>"
            guard msg.hasPrefix(prefix) else { apps = []; return }
            let body = String(msg.dropFirst(prefix.count))
            var list: [TVApp] = []
            for record in body.split(separator: ">", omittingEmptySubsequences: true) {
                let parts = record.components(separatedBy: "::")
                guard parts.count >= 2 else { continue }
                let flag = parts.last ?? ""
                list.append(TVApp(package: parts[0], name: parts[1],
                                  iconURL: parts.count > 2 ? parts[2] : "",
                                  versionName: parts.count > 4 ? parts[4] : "",
                                  isSystem: flag == "0"))
            }
            apps = list.sorted { ($0.isSystem ? 1 : 0, $0.name) < ($1.isSystem ? 1 : 0, $1.name) }
            if !appsSilent { setStatus("应用列表 \(apps.count) 个") }
            appsSilent = false
            if let sc = pendingShortcut {
                pendingShortcut = nil
                matchAndOpen(label: sc.label, keywords: sc.keywords,
                             packageKeywords: sc.packageKeywords, candidates: sc.candidates)
            }
        case "INSTALL":
            installReplied = true
            installReply = msg
            let state = fields.last ?? ""
            let map = ["installed": "安装完成", "installing": "电视正在安装…", "confirm_pending": "等你在电视上点「同意」", "denied": "电视上拒绝了安装"]
            installStatus = map[state] ?? "安装状态：\(state)"
            setStatus(installStatus)
            if state == "installed" { loadApps() }
        case "PROGRESS":
            installReplied = true
            installReply = msg
            // 223>>PROGRESS>>..>>..>>phase[>>progress]
            let phase = fields.count > 4 ? fields[4] : ""
            let prog = fields.count > 5 ? fields[5] : ""
            let name = ["1": "电视下载中", "3": "电视安装中", "5": "安装完成"][phase] ?? "阶段\(phase)"
            installStatus = "\(name)\(prog.isEmpty ? "" : " \(prog)%")"
        case "OPEN":
            if let p = pendingOpen {
                setStatus("电视已回复，正在打开\(p.label)")
                pendingOpen = nil; openFallbacks = []; openExhausted = nil
            } else {
                setStatus("已请求启动应用")
            }
        case "UNINSTALL":
            setStatus("已请求卸载，稍后刷新列表")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.loadApps() }
        default:
            break
        }
    }

    func loadApps(silent: Bool = false) {
        guard require() else { return }
        appsLoading = true
        appsSilent = silent
        sendRaw("223>>GET")
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.appsLoading else { return }
            self.appsLoading = false
            if let sc = self.pendingShortcut {
                // 列表没拉到：不盲发一串 OPEN，只试第一个候选并明说
                self.pendingShortcut = nil
                self.log("应用列表超时未回，\(sc.label) 只试第一个候选包名")
                if let first = sc.candidates.first {
                    self.setStatus("应用列表没拉到，只试候选包名打开\(sc.label)：\(first)")
                    self.openApp(package: first, label: sc.label) { [weak self] in
                        self?.shortcutPickLabel = sc.label
                    }
                } else {
                    self.setStatus("应用列表没拉到，手动选一个应用作为「\(sc.label)」")
                    self.shortcutPickLabel = sc.label
                }
            } else if !silent {
                self.setStatus("应用列表没回应（8秒超时），看诊断")
            }
            self.appsSilent = false
        }
    }

    /// 网络/设置/U盘/用户中心：先开记住的映射；否则按应用名/包名在电视应用列表里
    /// 匹配真实包名再 OPEN，匹配不到逐个试候选包名，全失败弹手动选应用页并记住
    func openShortcut(label: String, keywords: [String], packageKeywords: [String], candidates: [String]) {
        guard require() else { return }
        if let pkg = rememberedShortcut(label) {
            log("「\(label)」用记住的映射包名 \(pkg)")
            openApp(package: pkg, label: label) { [weak self] in
                self?.setStatus("记住的「\(label)」应用没回复，重新选一个")
                self?.shortcutPickLabel = label
            }
            return
        }
        if apps.isEmpty {
            pendingShortcut = (label, keywords, packageKeywords, candidates)
            setStatus("正在拉电视应用列表，匹配「\(label)」…")
            loadApps(silent: true)
        } else {
            matchAndOpen(label: label, keywords: keywords,
                         packageKeywords: packageKeywords, candidates: candidates)
        }
    }

    func rememberedShortcut(_ label: String) -> String? {
        let v = UserDefaults.standard.string(forKey: "shortcutPkg_\(label)") ?? ""
        return v.isEmpty ? nil : v
    }
    func clearShortcut(_ label: String) {
        UserDefaults.standard.removeObject(forKey: "shortcutPkg_\(label)")
        setStatus("已清除「\(label)」的记忆，下次点按重新自动匹配")
    }
    /// 手动选定：记住映射并立即 OPEN 验证
    func pickShortcut(label: String, app: TVApp) {
        UserDefaults.standard.set(app.package, forKey: "shortcutPkg_\(label)")
        log("手动选定「\(label)」→ 应用「\(app.name)」包名 \(app.package)，已记住")
        openApp(package: app.package, label: "\(label)（\(app.name)）")
    }

    private func matchAndOpen(label: String, keywords: [String],
                              packageKeywords: [String], candidates: [String]) {
        func hit(_ app: TVApp, _ how: String) {
            log("匹配「\(label)」→ 应用「\(app.name)」包名 \(app.package)（\(how)）")
            openApp(package: app.package, label: "\(label)（\(app.name)）") { [weak self] in
                self?.setStatus("匹配到的「\(app.name)」没回复，手动选一个作为「\(label)」")
                self?.shortcutPickLabel = label
            }
        }
        // 1. 应用名完全相等
        for kw in keywords {
            if let app = apps.first(where: { $0.name.caseInsensitiveCompare(kw) == .orderedSame }) {
                hit(app, "名称相等"); return
            }
        }
        // 2. 应用名包含关键词（同关键词取名称最短）
        for kw in keywords {
            let hits = apps.filter { $0.name.range(of: kw, options: .caseInsensitive) != nil }
                .sorted { $0.name.count < $1.name.count }
            if let app = hits.first { hit(app, "名称含\(kw)"); return }
        }
        // 3. 包名包含关键词（取包名最短）
        for kw in packageKeywords {
            let hits = apps.filter { $0.package.range(of: kw, options: .caseInsensitive) != nil }
                .sorted { $0.package.count < $1.package.count }
            if let app = hits.first { hit(app, "包名含\(kw)"); return }
        }
        log("应用列表 \(apps.count) 个里没匹配到「\(label)」（名称词 \(keywords.joined(separator: "/"))，包名词 \(packageKeywords.joined(separator: "/"))），逐个试候选包名：\(candidates.joined(separator: ", "))")
        guard let first = candidates.first else {
            setStatus("电视应用列表里没找到「\(label)」，手动选一个")
            shortcutPickLabel = label
            return
        }
        setStatus("列表里没找到「\(label)」，试候选包名 \(first)…")
        openApp(package: first, label: label, fallbacks: Array(candidates.dropFirst())) { [weak self] in
            self?.setStatus("候选包名都没回复，手动选一个应用作为「\(label)」")
            self?.shortcutPickLabel = label
        }
    }

    /// 打开电视应用（223 OPEN）；4秒无回复明说，不假装成功；有候选则间隔逐个试
    func openApp(package: String, label: String, fallbacks: [String] = [],
                 onExhausted: (() -> Void)? = nil) {
        guard require() else { return }
        pendingOpen = (label, package, Date())
        openFallbacks = fallbacks
        if let onExhausted { openExhausted = onExhausted }
        log("打开应用 \(label)：223>>OPEN>>\(package)")
        sendRaw("223>>OPEN>>\(package)")
        setStatus("已发送打开\(label)（\(package)），等电视回复…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, let p = self.pendingOpen, p.package == package else { return }
            self.pendingOpen = nil
            if let next = self.openFallbacks.first {
                let rest = Array(self.openFallbacks.dropFirst())
                self.log("\(p.package) 无回复，试下一个候选 \(next)")
                self.setStatus("\(p.package) 没回复，试下一个候选包名 \(next)…")
                self.openApp(package: next, label: p.label, fallbacks: rest)
            } else {
                self.setStatus("电视未回复打开\(p.label)（包名 \(p.package) 可能不对）")
                let exhausted = self.openExhausted
                self.openExhausted = nil
                exhausted?()
            }
        }
    }

    // MARK: 扫描
    func scan() {
        guard let ip = localWiFiIP() else { setStatus("拿不到手机 WiFi IP，确认连着 WiFi"); return }
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { setStatus("手机 IP 异常：\(ip)"); return }
        let base = parts.prefix(3).joined(separator: ".")
        scanning = true; found = []
        scanQueue = (1...254).map { "\(base).\($0)" }.filter { $0 != ip }
        scanActive = 0
        log("扫描 \(base).0/24 的 6553 端口…")
        for _ in 0..<32 { scanNext() }
    }

    private func scanNext() {
        guard scanning else { return }
        guard !scanQueue.isEmpty else {
            if scanActive == 0 {
                scanning = false
                setStatus(found.isEmpty ? "没扫到电视，确认电视开机、同一 WiFi，或手动填 IP" : "扫到 \(found.count) 台电视")
            }
            return
        }
        let ip = scanQueue.removeFirst()
        scanActive += 1
        let c = NWConnection(host: NWEndpoint.Host(ip), port: NWEndpoint.Port(rawValue: 6553)!, using: .tcp)
        scanConns[ip] = c
        var done = false
        var buf = Data()
        func finish(_ foundModel: String?) {
            DispatchQueue.main.async {
                guard !done else { return }
                done = true
                c.cancel()
                self.scanConns[ip] = nil
                self.scanActive -= 1
                if let m = foundModel, !self.found.contains(where: { $0.ip == ip }) {
                    self.found.append(FoundTV(ip: ip, model: m))
                    self.log("发现电视 \(ip) \(m)")
                }
                self.scanNext()
            }
        }
        c.stateUpdateHandler = { state in
            switch state {
            case .ready:
                let text = "159>>小智多屏>>1>>\(self.clientId)>>1"
                let payload = Data(text.utf8)
                var frame = Data([0, 0, UInt8((payload.count >> 8) & 0xFF), UInt8(payload.count & 0xFF)])
                frame.append(payload)
                c.send(content: frame, completion: .contentProcessed { _ in })
                func recv() {
                    c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                        if let data { buf.append(data) }
                        if buf.count >= 4 {
                            let len = buf.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
                            if buf.count >= 4 + len, len > 0 {
                                let body = String(data: buf.subdata(in: 4..<(4 + len)), encoding: .utf8) ?? ""
                                if body.hasPrefix("159>>") {
                                    let f = body.components(separatedBy: ">>")
                                    finish(f.count > 1 && !f[1].isEmpty ? f[1] : "电视")
                                    return
                                }
                                finish(nil); return
                            }
                        }
                        if isComplete || error != nil { finish(nil) } else { recv() }
                    }
                }
                recv()
            case .failed, .cancelled:
                finish(nil)
            default: break
            }
        }
        c.start(queue: .global(qos: .utility))
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) { finish(nil) }
    }

    func stopScan() {
        scanning = false
        scanQueue = []
        scanConns.values.forEach { $0.cancel() }
        scanConns = [:]; scanActive = 0
    }

    // MARK: 投屏
    private func cleanTitle(_ s: String) -> String {
        s.replacingOccurrences(of: "->", with: "-")
         .replacingOccurrences(of: ">>", with: "-")
         .replacingOccurrences(of: "\n", with: " ")
    }
    func addCastHistory(title: String, url: String) {
        let entry = CastHistoryCodec.encode(title: title, url: url)
        castHistory.removeAll { CastHistoryCodec.decode($0).url == url }
        castHistory.insert(entry, at: 0)
        if castHistory.count > 20 { castHistory = Array(castHistory.prefix(20)) }
        UserDefaults.standard.set(castHistory, forKey: "tvCastHistory")
    }
    func deleteCastHistory(_ entry: String) {
        castHistory.removeAll { $0 == entry }
        UserDefaults.standard.set(castHistory, forKey: "tvCastHistory")
    }
    func clearCastHistory() {
        castHistory = []
        UserDefaults.standard.removeObject(forKey: "tvCastHistory")
    }
    func castVideo(url: String, title: String) {
        guard require() else { return }
        hasCast = true; playPosition = 0; playDuration = 0
        startKeepAliveIfNeeded()
        sendRaw("133>>Video")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.sendRaw("134>>\(url)->\(self?.cleanTitle(title) ?? title)->null->null->null->false->1920->1080")
            self?.setStatus("已投屏视频：\(title)")
        }
    }
    func castAudio(url: String, title: String) {
        guard require() else { return }
        hasCast = true
        startKeepAliveIfNeeded()
        sendRaw("133>>Audio")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.sendRaw("134>>\(url)->\(self?.cleanTitle(title) ?? title)->null->null->null")
            self?.setStatus("已投屏音乐：\(title)")
        }
    }
    func castImage(url: String, title: String) {
        guard require() else { return }
        sendRaw("133>>Image>>0")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.sendRaw("134>>\(url)")
            self?.setStatus("已投屏图片：\(title)")
        }
    }
    func castDocument(url: String, title: String) {
        guard require() else { return }
        sendRaw("224>>\(url)")
        setStatus("已投屏文档：\(title)（电视不支持时会没反应）")
    }

    /// 本地文件投屏：复制到临时目录 → 起服务 → 按类型发命令
    func castLocalFile(_ src: URL, kind: String) {
        guard require() else { return }
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        let ext = src.pathExtension.lowercased()
        let title = src.deletingPathExtension().lastPathComponent
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("cast-\(UUID().uuidString).\(ext.isEmpty ? "bin" : ext)")
        do {
            try FileManager.default.copyItem(at: src, to: tmp)
        } catch {
            setStatus("读取文件失败：\(error.localizedDescription)"); return
        }
        media.serve(file: tmp) { [weak self] url in
            guard let self else { return }
            guard let url else { self.setStatus("投屏服务没起来，确认手机连着 WiFi"); return }
            switch kind {
            case "video": self.castVideo(url: url, title: title)
            case "audio": self.castAudio(url: url, title: title)
            case "image": self.castImage(url: url, title: title)
            default: self.castDocument(url: url, title: title)
            }
        }
    }

    func castImageData(_ data: Data) {
        guard require() else { return }
        guard let img = UIImage(data: data), let jpg = img.jpegData(compressionQuality: 0.9) else {
            setStatus("图片解不开"); return
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cast-\(UUID().uuidString).jpg")
        do { try jpg.write(to: tmp) } catch { setStatus("写临时图片失败"); return }
        media.serve(file: tmp) { [weak self] url in
            guard let url else { self?.setStatus("投屏服务没起来"); return }
            self?.castImage(url: url, title: "照片")
        }
    }

    // MARK: 应用推送
    func pushAPK(file: URL, package: String, name: String, versionCode: String) {
        guard require() else { return }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("push-\(UUID().uuidString).apk")
        do { try FileManager.default.copyItem(at: file, to: tmp) }
        catch { setStatus("读取 APK 失败：\(error.localizedDescription)"); return }
        let size = ((try? FileManager.default.attributesOfItem(atPath: tmp.path))?[.size] as? NSNumber)?.int64Value ?? 0
        installStatus = "算 MD5…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let md5 = Self.md5(of: tmp)
            DispatchQueue.main.async {
                guard let self else { return }
                self.media.serve(file: tmp) { url in
                    guard let url else {
                        self.installStatus = "投屏服务没起来，APK 推不了（确认手机连着 WiFi）"
                        self.setStatus(self.installStatus)
                        return
                    }
                    let vc = versionCode.isEmpty ? "1" : versionCode
                    self.installReply = ""
                    self.installReplied = false
                    self.installSentAt = Date()
                    self.installStatus = "已发送，等待电视确认…（电视屏幕应弹「同意」）"
                    self.log("INSTALL 包名=\(package) 应用名=\(name) versionCode=\(vc) 大小=\(size) MD5=\(md5)")
                    self.log("INSTALL URL=\(url)（appMd5/filePathMd5 暂填文件 MD5）")
                    self.sendRaw("223>>INSTALL>>\(package)>>\(name)>>\(url)>>2>>\(vc)>>\(size)>>\(md5)>>\(md5)>>null>>\(md5)")
                    let sentAt = self.installSentAt
                    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                        guard let self, self.installSentAt == sentAt, !self.installReplied else { return }
                        self.installStatus = "电视未回复（10秒）：可能没弹确认或命令被拒，看「我的」诊断日志里有没有 HTTP 请求"
                        self.setStatus(self.installStatus)
                    }
                }
            }
        }
    }

    static func md5(of file: URL) -> String {
        var hasher = Insecure.MD5()
        if let fh = try? FileHandle(forReadingFrom: file) {
            while let chunk = try? fh.read(upToCount: 1_048_576), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            try? fh.close()
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: WOL 开机
    func wakeOnLAN() {
        let mac = macFull.isEmpty ? (UserDefaults.standard.string(forKey: "tvMAC") ?? "") : macFull
        let hex = mac.filter { $0.isHexDigit }
        guard hex.count == 12 else {
            setStatus("还没拿到电视 MAC（先连一次电视），WOL 发不了"); return
        }
        var macBytes: [UInt8] = []
        var idx = hex.startIndex
        for _ in 0..<6 {
            let next = hex.index(idx, offsetBy: 2)
            macBytes.append(UInt8(hex[idx..<next], radix: 16) ?? 0)
            idx = next
        }
        var packet = Data(repeating: 0xFF, count: 6)
        for _ in 0..<16 { packet.append(contentsOf: macBytes) }
        var targets = ["255.255.255.255"]
        if let ip = localWiFiIP() {
            let p = ip.split(separator: ".")
            if p.count == 4 { targets.append("\(p[0]).\(p[1]).\(p[2]).255") }
        }
        if !tvIP.isEmpty { targets.append(tvIP) }
        for target in targets {
            let c = NWConnection(host: NWEndpoint.Host(target), port: NWEndpoint.Port(rawValue: 7778)!, using: .udp)
            c.stateUpdateHandler = { [weak self] state in
                if case .ready = state {
                    for _ in 0..<5 { c.send(content: packet, completion: .contentProcessed { _ in }) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { c.cancel() }
                } else if case .failed(let e) = state {
                    self?.log("WOL 发往 \(target) 失败：\(e)")
                    c.cancel()
                }
            }
            c.start(queue: .global(qos: .utility))
        }
        setStatus("WOL 开机包已发（电视待机设置不支持时不会开机）")
    }
}
