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
    var kind: Kind = .unlock
    var timestamp: Double = 0
    enum Kind { case unlock, lock, doorClosed, doorOpened }
    var kindText: String {
        switch kind {
        case .unlock: return "开门"
        case .lock: return "锁门"
        case .doorClosed: return "关门"
        case .doorOpened: return "开门"
        }
    }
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
    @Published var hasLockRecords = false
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

        var entries: [OpenLogEntry] = []
        let logs = await c.openLogs()
        if logs.success, let r = logs.result as? [String: Any],
           let arr = r["logs"] as? [[String: Any]] {
            entries += arr.map { Self.parseLog($0) }
        } else {
            messages.append("开门记录失败：\(logs.summaryLine)")
        }
        // 锁门事件不在 open-logs 里（只有解锁码）。第四版带 codes 查无锁门条，
        // 第五版不带 codes 全量拉上报日志，本地识别关锁/开关门 code 再合并。
        let report = await c.reportLogs()
        if report.success {
            entries += Self.reportLogArray(report).compactMap { Self.parseReportLog($0) }
        }
        openLogs = Array(entries.sorted { $0.timestamp > $1.timestamp }.prefix(30))
        hasLockRecords = openLogs.contains { $0.kind == .lock || $0.kind == .doorClosed }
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
        var ts: Double = 0
        if let t = item["update_time"] as? Double {
            ts = t > 10_000_000_000 ? t / 1000 : t
            timeText = Self.timeText(ts)
        }
        let kind: OpenLogEntry.Kind = code == "lock_record" ? .lock : .unlock
        return OpenLogEntry(title: name, timeText: timeText, code: code,
                            kind: kind, timestamp: ts)
    }


    static func timeText(_ seconds: Double) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        return fmt.string(from: Date(timeIntervalSince1970: seconds))
    }

    /// 上报日志结果数组（兼容 result.logs 与 result 直接是数组两种形态）。
    static func reportLogArray(_ r: APIResult) -> [[String: Any]] {
        if let dict = r.result as? [String: Any],
           let arr = dict["logs"] as? [[String: Any]] { return arr }
        if let arr = r.result as? [[String: Any]] { return arr }
        return []
    }

    /// 上报日志一条 → 开关门记录。识别关锁/开合类 code；
    /// unlock 类已在 open-logs 里，这里跳过防重复；open_close 布尔极性未证实不猜。
    static func parseReportLog(_ item: [String: Any]) -> OpenLogEntry? {
        guard let code = item["code"] as? String else { return nil }
        let value = item["value"]
        var ts: Double = 0
        if let t = item["event_time"] as? Double {
            ts = t > 10_000_000_000 ? t / 1000 : t
        }
        let lower = code.lowercased()
        if lower.contains("unlock") { return nil }
        switch code {
        case "lock_record":
            return OpenLogEntry(title: "关锁", timeText: timeText(ts), code: code,
                                kind: .lock, timestamp: ts)
        case "closed_opened", "door_state", "open_closed":
            let v = ((value as? String) ?? "").lowercased()
            if v == "closed" || v == "close" {
                return OpenLogEntry(title: "门已关", timeText: timeText(ts), code: code,
                                    kind: .doorClosed, timestamp: ts)
            }
            if v == "open" || v == "opened" {
                return OpenLogEntry(title: "门已开", timeText: timeText(ts), code: code,
                                    kind: .doorOpened, timestamp: ts)
            }
            return nil
        default:
            // 含 lock 的非 unlock code（如 lock_state/motor_lock）按锁门事件标，标题带 code 供核对
            if lower.contains("lock") {
                return OpenLogEntry(title: "锁门（\(code)）", timeText: timeText(ts),
                                    code: code, kind: .lock, timestamp: ts)
            }
            return nil
        }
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
        case "unlock_remote", "unlock_phone_remote": return "远程开门"
        case "unlock_voice_remote": return "语音远程开门"
        case "unlock_identity_card": return "身份证开门"
        case "unlock_eye": return "虹膜开门"
        case "unlock_hand": return "掌纹开门"
        case "unlock_finger_vein": return "指静脉开门"
        case "unlock_ble": return "蓝牙开门"
        case "unlock_emergency": return "应急密码开门"
        case "unlock_double": return "组合开门"
        case "open_inside": return "门内打开"
        case "lock_record": return "关锁"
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
        await addReportLogProbe(c: c, items: &items)
    }

    /// 第 15 项：上报日志探针。不带 codes 拉近 7 天，统计 code 种类/条数/最近时间，
    /// 并看告警记录事件类型分布，定位关锁事件到底以什么 code 上报（值打码）。
    private func addReportLogProbe(c: TuyaClient, items: inout [DiagItem]) async {
        var lines: [String] = []
        var ok = false
        let report = await c.reportLogs(days: 7, size: 100)
        if report.success {
            ok = true
            let arr = Self.reportLogArray(report)
            lines.append("上报日志近7天：共 \(arr.count) 条")
            var byCode: [String: (count: Int, latest: Double, sample: String)] = [:]
            for item in arr {
                guard let code = item["code"] as? String else { continue }
                var ts: Double = 0
                if let t = item["event_time"] as? Double {
                    ts = t > 10_000_000_000 ? t / 1000 : t
                }
                let rawValue = item["value"].map { String(describing: $0) } ?? ""
                let sample = rawValue.count > 24 ? Mask.middle(rawValue, keep: 4) : rawValue
                var entry = byCode[code] ?? (0, 0, sample)
                entry.count += 1
                if ts > entry.latest { entry.latest = ts; entry.sample = sample }
                byCode[code] = entry
            }
            for (code, e) in byCode.sorted(by: { $0.value.count > $1.value.count }) {
                lines.append("\(code)：\(e.count) 条，最近 \(Self.timeText(e.latest))，值=\(e.sample)")
            }
            if arr.isEmpty {
                lines.append("上报日志为空：平台近7天没给这把锁的上报事件")
            }
        } else {
            lines.append("上报日志拉取失败：\(report.summaryLine)")
        }
        let alarm = await c.alarmLogs(pageSize: 50)
        if alarm.success, let r = alarm.result as? [String: Any],
           let arr = r["logs"] as? [[String: Any]] {
            var byCode: [String: Int] = [:]
            for item in arr {
                let status = item["status"] as? [String: Any] ?? [:]
                let code = status["code"] as? String ?? "(无code)"
                byCode[code, default: 0] += 1
            }
            let dist = byCode.sorted { $0.value > $1.value }
                .map { "\($0.key)×\($0.value)" }.joined(separator: "，")
            lines.append("告警记录事件分布（近50条）：\(dist.isEmpty ? "无" : dist)")
        }
        items.append(DiagItem(name: "15. 上报日志探针（找关锁 code）",
                              state: ok ? .ok : .fail,
                              detail: lines.joined(separator: "\n"),
                              json: ""))
        diagItems = items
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
        videoDiag = autoRetry ? ["自动重试：上一流一直不出画面，重新取流再试一次"] : []
        hlsURL = nil

        // 第四版：带 uid 只试 1 次（115001 已证实恒忙，不再重试拖时间），失败直接无 uid；
        // 播放走本地 HTTP 服务解密托管（见 LocalHLS.swift）。
        let uid = await c.ensureUID()
        var lines = videoDiag
        lines.append("uid：\(uid.isEmpty ? "为空（token 接口没返回）" : "已拿到（打码 \(Mask.middle(uid, keep: 3))）")")
        var r: APIResult? = nil
        var variant = ""
        let res = await c.allocateStream(type: "hls", withUID: true)
        if res.success {
            r = res
            variant = "带 uid（官方 HLS 文档写法）"
            lines.append("带 uid 取流：成功")
        } else {
            lines.append("带 uid 取流：失败（\(res.summaryLine)），直接改无 uid")
            let r2 = await c.allocateStream(type: "hls")
            if r2.success {
                r = r2
                variant = "无 uid（带 uid 失败后兜底）"
                lines.append("无 uid 取流：成功")
            } else {
                lines.append("无 uid 取流：失败（\(r2.summaryLine)）")
                r = r2
            }
        }
        lines.append("实际使用：\(variant.isEmpty ? "无（两种变体都失败）" : variant)")
        lines.append("播放方式：分片拉取解密+TS 解复用+H.264 自研显示层（第五版，AAC 未播）")
        videoDiag = lines

        if let r, r.success, let result = r.result as? [String: Any],
           let urlStr = result["url"] as? String, let url = URL(string: urlStr) {
            hlsURL = url
            hlsGeneration += 1
            videoMessage = "已取到 HLS 地址（\(variant)），自研解码播放中。黑屏把下面诊断整块截图。"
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
