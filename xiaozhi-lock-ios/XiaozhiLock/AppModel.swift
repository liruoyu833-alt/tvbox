import Foundation
import SwiftUI

struct DiagItem: Identifiable {
    let id = UUID()
    var name: String
    var state: State = .pending
    var detail: String = ""
    var json: String = ""
    enum State { case pending, running, ok, fail }
}

struct OpenLogEntry: Identifiable {
    let id = UUID()
    var title: String
    var timeText: String
    var code: String
}

@MainActor
final class AppModel: ObservableObject {
    @Published var accessID: String = CredentialStore.load(key: "accessID")
    @Published var deviceID: String = CredentialStore.load(key: "deviceID")
    @Published var hasSecret: Bool = !CredentialStore.load(key: "accessSecret").isEmpty

    @Published var deviceName: String = ""
    @Published var category: String = ""
    @Published var productName: String = ""
    @Published var isOnline: Bool? = nil
    @Published var dps: [(code: String, value: String)] = []
    @Published var openLogs: [OpenLogEntry] = []
    @Published var homeMessage: String = ""
    @Published var loadingHome = false

    @Published var diagItems: [DiagItem] = []
    @Published var diagRunning = false

    @Published var hlsURL: URL? = nil
    @Published var hlsGeneration: Int = 0
    @Published var videoMessage: String = ""
    @Published var videoDiag: [String] = []
    @Published var supportsWebRTC: Bool? = nil
    @Published var loadingVideo = false
    private var videoAutoRetried = false

    @Published var unlockMessage: String = ""
    @Published var unlocking = false

    private var client: TuyaClient? = nil

    var hasCredentials: Bool {
        !accessID.isEmpty && hasSecret && !deviceID.isEmpty
    }

    func saveCredentials(accessID newID: String, secret newSecret: String, deviceID newDevice: String) {
        let id = newID.trimmingCharacters(in: .whitespacesAndNewlines)
        let dev = newDevice.trimmingCharacters(in: .whitespacesAndNewlines)
        let sec = newSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !id.isEmpty { CredentialStore.save(id, key: "accessID"); accessID = id }
        if !dev.isEmpty { CredentialStore.save(dev, key: "deviceID"); deviceID = dev }
        if !sec.isEmpty { CredentialStore.save(sec, key: "accessSecret"); hasSecret = true }
        client = nil
    }

    func clearCredentials() {
        CredentialStore.clearAll()
        accessID = ""; deviceID = ""; hasSecret = false
        client = nil
    }

    private func makeClient() -> TuyaClient? {
        guard hasCredentials else { return nil }
        if let client { return client }
        let c = TuyaClient(accessID: accessID,
                           accessSecret: CredentialStore.load(key: "accessSecret"),
                           deviceID: deviceID)
        client = c
        return c
    }

    var batteryText: String? {
        let keys = ["battery_percentage", "residual_electricity", "va_battery",
                    "battery_value", "electricity"]
        for k in keys {
            if let dp = dps.first(where: { $0.code == k }) { return dp.value + "%" }
        }
        if let dp = dps.first(where: { $0.code == "battery_state" }) { return dp.value }
        return nil
    }

    // MARK: - 首页刷新

    func refreshHome() async {
        guard let c = makeClient() else {
            homeMessage = "还没填凭据，先去设置页填 Access ID / Secret / Device ID"
            return
        }
        loadingHome = true
        defer { loadingHome = false }
        var messages: [String] = []

        let detail = await c.deviceDetailV2()
        if detail.success, let r = detail.result as? [String: Any] {
            deviceName = (r["custom_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (r["name"] as? String) ?? ""
            category = r["category"] as? String ?? ""
            productName = r["product_name"] as? String ?? ""
            isOnline = r["is_online"] as? Bool
        } else {
            let v1 = await c.deviceDetailV1()
            if v1.success, let r = v1.result as? [String: Any] {
                deviceName = r["name"] as? String ?? ""
                category = r["category"] as? String ?? ""
                productName = r["product_name"] as? String ?? ""
                isOnline = r["online"] as? Bool
                if let status = r["status"] as? [[String: Any]] { parseDPs(status) }
            } else {
                messages.append("设备详情失败：\(detail.summaryLine)；旧版接口：\(v1.summaryLine)")
            }
        }

        let status = await c.deviceStatusDP()
        if status.success, let arr = status.result as? [[String: Any]] {
            parseDPs(arr)
        } else if dps.isEmpty {
            messages.append("状态 DP 失败：\(status.summaryLine)")
        }

        let logs = await c.openLogs()
        if logs.success, let r = logs.result as? [String: Any],
           let arr = r["logs"] as? [[String: Any]] {
            openLogs = arr.map { Self.parseLog($0) }
        } else {
            messages.append("开门记录失败：\(logs.summaryLine)")
        }
        homeMessage = messages.joined(separator: "\n")
    }

    private func parseDPs(_ arr: [[String: Any]]) {
        dps = arr.compactMap { item in
            guard let code = item["code"] as? String else { return nil }
            let value = item["value"].map { String(describing: $0) } ?? ""
            return (code: code, value: value)
        }
    }

    static func parseLog(_ item: [String: Any]) -> OpenLogEntry {
        let status = item["status"] as? [String: Any] ?? [:]
        let code = status["code"] as? String ?? ""
        let name = (item["unlock_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (item["nick_name"] as? String)
            ?? Self.unlockCodeName(code)
        var timeText = ""
        if let t = item["update_time"] as? Double {
            let seconds = t > 10_000_000_000 ? t / 1000 : t
            let fmt = DateFormatter()
            fmt.dateFormat = "MM-dd HH:mm"
            timeText = fmt.string(from: Date(timeIntervalSince1970: seconds))
        }
        return OpenLogEntry(title: name, timeText: timeText, code: code)
    }

    static func unlockCodeName(_ code: String) -> String {
        switch code {
        case "unlock_fingerprint": return "指纹开门"
        case "unlock_password": return "密码开门"
        case "unlock_temporary": return "临时密码开门"
        case "unlock_dynamic": return "动态密码开门"
        case "unlock_card": return "刷卡开门"
        case "unlock_face": return "人脸开门"
        case "unlock_key": return "钥匙开门"
        case "unlock_app": return "App 远程开门"
        default: return code.isEmpty ? "开门记录" : code
        }
    }

    // MARK: - 一键诊断

    func runDiagnostics() async {
        guard let c = makeClient() else {
            diagItems = [DiagItem(name: "凭据", state: .fail,
                                  detail: "还没填凭据，先去设置页填写")]
            return
        }
        diagRunning = true
        defer { diagRunning = false }

        var items: [DiagItem] = []
        func add(_ name: String, _ r: APIResult) {
            items.append(DiagItem(name: name,
                                  state: r.success ? .ok : .fail,
                                  detail: r.summaryLine,
                                  json: Mask.prettyJSON(r.raw)))
            diagItems = items
        }

        diagItems = [DiagItem(name: "正在逐项测试…", state: .running)]
        add("1. 获取 token", await c.fetchToken())
        add("2. 设备详情（新版 v2）", await c.deviceDetailV2())
        add("3. 设备详情（旧版 v1）", await c.deviceDetailV1())
        add("4. 设备状态 DP", await c.deviceStatusDP())
        add("5. 开门记录", await c.openLogs(pageSize: 5))
        add("6. 告警记录", await c.alarmLogs(pageSize: 5))
        add("7. 远程开锁方式查询", await c.remoteUnlocks())

        let webrtc = await c.webrtcConfigs()
        if let r = webrtc.result as? [String: Any] {
            supportsWebRTC = r["supports_webrtc"] as? Bool
        }
        add("8. WebRTC 配置", webrtc)

        let diagUID = await c.ensureUID()
        var hls = await c.allocateStream(type: "hls", withUID: true)
        var hlsVariant = "带 uid（官方 HLS 文档写法）"
        if !hls.success {
            let fallback = await c.allocateStream(type: "hls")
            if fallback.success { hls = fallback; hlsVariant = "无 uid（带 uid 失败后兜底）" }
        }
        if hls.success, let r = hls.result as? [String: Any],
           let urlStr = r["url"] as? String {
            hlsURL = URL(string: urlStr)
            hlsGeneration += 1
        }
        items.append(DiagItem(name: "9. HLS 取流（\(hlsVariant)，uid \(diagUID.isEmpty ? "为空" : "已拿到")）",
                              state: hls.success ? .ok : .fail,
                              detail: hls.summaryLine,
                              json: Mask.prettyJSON(hls.raw)))
        diagItems = items
        add("10. RTSP 取流", await c.allocateStream(type: "rtsp"))
        add("11. 云存储开关查询", await c.cloudStorageSwitchQuery())
        add("12. 云存储录像时间线（近24h）", await c.cloudStorageTimeline())
        add("13. 门锁相册 albums-media", await c.doorLockAlbums())
        add("14. 最近告警封面图", await c.latestMediaURL(fileType: 2))
    }

    // MARK: - 视频

    func loadVideo(autoRetry: Bool = false) async {
        guard let c = makeClient() else {
            videoMessage = "还没填凭据，先去设置页填写"
            return
        }
        if !autoRetry { videoAutoRetried = false }
        loadingVideo = true
        defer { loadingVideo = false }
        videoMessage = ""
        videoDiag = autoRetry ? ["自动重试：上一流 rate 一直为 0，重新取流再试一次"] : []
        hlsURL = nil

        // 第三版：带 uid 变体遇 115001 rtc server busy 时间隔重试（最多 3 次），
        // 仍失败再兜底无 uid；播放走 HLSProxy 代理补 signInfo（见 HLSProxy.swift）。
        let uid = await c.ensureUID()
        var lines = videoDiag
        lines.append("uid：\(uid.isEmpty ? "为空（token 接口没返回）" : "已拿到（打码 \(Mask.middle(uid, keep: 3))）")")
        var r: APIResult? = nil
        var variant = ""
        for attempt in 1...3 {
            let res = await c.allocateStream(type: "hls", withUID: true)
            if res.success {
                r = res
                variant = "带 uid（官方 HLS 文档写法）"
                lines.append("带 uid 取流：第 \(attempt) 次成功")
                break
            }
            lines.append("带 uid 取流：第 \(attempt) 次失败（\(res.summaryLine)）")
            if res.code != 115001 { break }
            if attempt < 3 {
                lines.append("rtc server busy，\(attempt * 2) 秒后重试…")
                videoDiag = lines
                try? await Task.sleep(nanoseconds: UInt64(attempt * 2) * 1_000_000_000)
            }
        }
        if r == nil {
            let r2 = await c.allocateStream(type: "hls")
            if r2.success {
                r = r2
                variant = "无 uid（带 uid 重试后兜底）"
                lines.append("无 uid 取流：成功")
            } else {
                lines.append("无 uid 取流：失败（\(r2.summaryLine)）")
                r = r2
            }
        }
        lines.append("实际使用：\(variant.isEmpty ? "无（两种变体都失败）" : variant)")
        lines.append("播放方式：代理拦截清单/密钥/分片并补 signInfo（第三版）")
        videoDiag = lines

        if let r, r.success, let result = r.result as? [String: Any],
           let urlStr = result["url"] as? String, let url = URL(string: urlStr) {
            hlsURL = url
            hlsGeneration += 1
            videoMessage = "已取到 HLS 地址（\(variant)），代理补签播放中。黑屏把下面诊断整块截图。"
            Task { await self.probeManifest(url: url) }
        } else {
            videoMessage = "HLS 取流失败：\(r?.summaryLine ?? "未知")。看下面诊断行是哪种变体失败。"
        }
    }

    /// 播放器卡住（rate 一直 0）时由 PlayerBox 回调，自动重取流一次。
    func retryVideoOnce() {
        guard !videoAutoRetried, !loadingVideo else { return }
        videoAutoRetried = true
        Task { await loadVideo(autoRetry: true) }
    }

    /// 清单结构 + 密钥/分片解密探针（实现见 HLSProxy.swift 的 HLSProbe），不回显签名。
    private func probeManifest(url: URL) async {
        let out = await HLSProbe.lines(manifestURL: url)
        videoDiag.append(contentsOf: out)
    }

    // MARK: - 远程开锁（仅用户二次确认后调用）

    func remoteUnlock() async {
        guard let c = makeClient() else {
            unlockMessage = "还没填凭据"
            return
        }
        unlocking = true
        defer { unlocking = false }
        unlockMessage = "正在取开锁票据…"
        let ticket = await c.passwordTicket()
        guard ticket.success, let r = ticket.result as? [String: Any],
              let ticketID = r["ticket_id"] as? String else {
            unlockMessage = "取票据失败：\(ticket.summaryLine)"
            return
        }
        unlockMessage = "票据已取到，正在下发免密开门…"
        let open = await c.passwordFreeOpenDoor(ticketID: ticketID)
        if open.success {
            unlockMessage = "开门指令已受理（result=\(String(describing: open.result ?? ""))），请以锁实际动作和开门记录为准"
        } else {
            unlockMessage = "免密开门失败：\(open.summaryLine)。可能锁未开启远程开锁，或此型号不支持该方式，先看诊断页第 7 项。"
        }
    }
}
