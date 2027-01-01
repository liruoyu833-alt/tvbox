import Foundation

// MARK: - 桥接镜像共享配置（主 App 与 Broadcast Extension 共用同一份源码）
// 共享通道：App Group（group.com.zhi.xiaozhitv）容器文件 + suite UserDefaults。
// 自签/重签时 App Group entitlement 可能被剥离，容器会拿不到（containerURL=nil）。
// 那种情况下不假装共享成功：主 App 界面明说，扩展退回默认车机固定地址
// 198.18.34.15:27183 + 720p（手机连车机热点时领克 ADB/桥接都是这个固定地址），
// 镜像仍可工作（默认高清 1080p）；连接失败以系统广播错误弹窗 + 本文件日志（若可写）明说。

enum BridgeShared {
    static let appGroupID = "group.com.zhi.xiaozhitv"
    static let extensionBundleID = "com.zhi.xiaozhitv.broadcast"
    static let bridgePackage = "com.zhi.bridge"
    static let bridgePort: UInt16 = 27183
    static let defaultCarIP = "198.18.34.15"
    static let bundledAPKName = "xiaozhi-bridge"
    static let bundledAPKExt = "apk"

    // 推流协议帧头：16 字节大端
    // magic "XZBR"(4) + type(1) + flags(1) + reserved(2) + payload 长度(4) + 时间戳 ms 低 32 位(4)
    enum FrameType: UInt8 {
        case config = 1      // SPS/PPS，Annex B
        case video = 2       // H.264 帧，Annex B，flags bit0 = 关键帧
        case heartbeat = 3   // 空 payload
        case end = 4         // 结束，空 payload
        case audioConfig = 5 // AAC AudioSpecificConfig（2 字节）
        case audio = 6       // AAC-LC 裸帧（无 ADTS），时间戳同视频基准
        case stats = 7       // 发送端档位/码率/丢帧文本（桥接 HUD 显示）
    }

    struct Config: Codable, Equatable {
        var carIP: String = BridgeShared.defaultCarIP
        var longSide: Int = 1920          // 默认高清 1080p；720p=1280（按长边缩放，保持宽高比）
        var fps: Int = 30
        var bitrate: Int = 8_000_000
        var updatedAt: Double = 0

        var resolutionLabel: String {
            if longSide < 1920 { return "流畅720p" }
            return bitrate >= 15_000_000 ? "极致1080p" : "高清1080p"
        }
        /// 清晰度档位：0=流畅720p/4Mbps 1=高清1080p/8Mbps（默认） 2=极致1080p/15Mbps
        static func make(carIP: String, quality: Int) -> Config {
            let q = min(2, max(0, quality))
            return Config(carIP: carIP,
                   longSide: q == 0 ? 1280 : 1920,
                   fps: 30,
                   bitrate: [4_000_000, 8_000_000, 15_000_000][q],
                   updatedAt: Date().timeIntervalSince1970)
        }
        static func make(carIP: String, resolution1080: Bool) -> Config {
            make(carIP: carIP, quality: resolution1080 ? 1 : 0)
        }
    }

    struct LoadedConfig {
        let config: Config
        let source: String   // 配置来源，进扩展日志/主 App 界面，不假装
    }

    // MARK: App Group 可用性
    static var containerURL: URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID)
    }
    /// 只有拿到共享容器才算 App Group 真生效；suite UserDefaults 无 entitlement 时
    /// 也可能返回非 nil 但并不共享，不能拿它当证据。
    static var isGroupAvailable: Bool { containerURL != nil }

    private static var configFileURL: URL? {
        containerURL?.appendingPathComponent("bridge-config.json")
    }
    private static var logFileURL: URL? {
        containerURL?.appendingPathComponent("bridge-extension.log")
    }
    private static var suite: UserDefaults? { UserDefaults(suiteName: appGroupID) }

    private static let suiteIPKey = "bridgeCarIP"
    private static let suiteLongSideKey = "bridgeLongSide"
    private static let suiteFPSKey = "bridgeFPS"
    private static let suiteBitrateKey = "bridgeBitrate"

    /// 主 App 写配置。返回 true 才表示真写进共享容器；false 时界面必须明说。
    @discardableResult
    static func writeConfig(_ config: Config) -> Bool {
        guard let file = configFileURL else { return false }
        do {
            let data = try JSONEncoder().encode(config)
            try data.write(to: file, options: .atomic)
        } catch {
            return false
        }
        if let suite {
            suite.set(config.carIP, forKey: suiteIPKey)
            suite.set(config.longSide, forKey: suiteLongSideKey)
            suite.set(config.fps, forKey: suiteFPSKey)
            suite.set(config.bitrate, forKey: suiteBitrateKey)
            suite.synchronize()
        }
        return true
    }

    /// 扩展读配置：容器文件 → suite → 默认固定地址。来源一并返回记日志。
    static func readConfig() -> LoadedConfig {
        if let file = configFileURL,
           let data = try? Data(contentsOf: file),
           let cfg = try? JSONDecoder().decode(Config.self, from: data),
           isValidIPv4(cfg.carIP) {
            return LoadedConfig(config: sanitized(cfg),
                                source: "App Group 共享配置")
        }
        if let suite, let ip = suite.string(forKey: suiteIPKey),
           isValidIPv4(ip), isGroupAvailable {
            var cfg = Config(carIP: ip)
            let side = suite.integer(forKey: suiteLongSideKey)
            if side > 0 { cfg.longSide = side }
            let fps = suite.integer(forKey: suiteFPSKey)
            if fps > 0 { cfg.fps = fps }
            let br = suite.integer(forKey: suiteBitrateKey)
            if br > 0 { cfg.bitrate = br }
            return LoadedConfig(config: sanitized(cfg),
                                source: "App Group UserDefaults")
        }
        return LoadedConfig(
            config: Config(),
            source: isGroupAvailable
                ? "共享配置为空，用默认固定地址 \(defaultCarIP) + 高清1080p"
                : "App Group 未生效（自签可能剥离），用默认固定地址 \(defaultCarIP) + 高清1080p")
    }

    private static func sanitized(_ cfg: Config) -> Config {
        var c = cfg
        if !(640...1920).contains(c.longSide) { c.longSide = 1920 }
        if !(10...60).contains(c.fps) { c.fps = 30 }
        if !(500_000...20_000_000).contains(c.bitrate) {
            c.bitrate = c.longSide >= 1920 ? 8_000_000 : 4_000_000
        }
        return c
    }

    static func isValidIPv4(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { p in
            !p.isEmpty && p.count <= 3 && p.allSatisfy { $0.isNumber }
                && (Int(p).map { (0...255).contains($0) } ?? false)
        }
    }

    // MARK: 扩展日志（写共享容器，主 App 投屏页可读；容器不可用时写不进去）
    private static let logLock = NSLock()

    static func appendLog(_ line: String) {
        guard let file = logFileURL else { return }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        let text = "[\(f.string(from: Date()))] \(line)\n"
        logLock.lock()
        defer { logLock.unlock() }
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(text.utf8))
            // 超过约 128KB 截掉前半，避免无限增长
            if let size = try? handle.offset(), size > 128 * 1024,
               let all = try? Data(contentsOf: file) {
                let tail = all.suffix(64 * 1024)
                try? Data(tail).write(to: file, options: .atomic)
            }
        } else {
            try? Data(text.utf8).write(to: file, options: .atomic)
        }
    }

    static func readLog() -> String? {
        guard let file = logFileURL,
              let data = try? Data(contentsOf: file), !data.isEmpty else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func clearLog() {
        guard let file = logFileURL else { return }
        try? FileManager.default.removeItem(at: file)
    }
}
