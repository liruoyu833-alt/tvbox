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


struct AlarmEntry: Identifiable {
    let id = UUID()
    var title: String
    var detail: String
    var timeText: String
    var timestamp: Double
    // 第十一版：alarm-logs media_infos（事件视频/封面）
    var fileURL: String = ""
    var fileKey: String = ""
    var mediaURL: String = ""
    var mediaKey: String = ""
}

struct AlbumItem: Identifiable {
    let id = UUID()
    var eventType: Int
    var typeName: String
    var timeText: String
    var timestamp: Double
    var fileURL: String
    var fileKey: String
    var mediaPath: String = ""
    var mediaKey: String = ""
    var mediaBucket: String = ""
    var fileBucket: String = ""
    var filePath: String = ""
    var angle: Int = 90
    var mediaSource: String = ""  // 视频来源：相册/开门记录/告警记录
    // 第二十八版：相册条目全部字段诊断（打码）+ 未用密钥类字段候选
    var fieldDiag: String = ""
    var extraKeys: [(name: String, value: String)] = []
    var fileID: String = ""  // 第二十九版：密钥派生种子
}

struct TempPasswordItem: Identifiable {
    var id: String
    var name: String
    var phaseText: String
    var effectiveText: String
    var invalidText: String
}

struct MemberItem: Identifiable {
    let id = UUID()
    var name: String
    var roleText: String
    var unlockNames: [String]
}

struct SceneItem: Identifiable {
    var id: String
    var name: String
    var homeID: String
    var homeName: String
}

struct LockSettingItem: Identifiable {
    var id: String { code }
    var code: String
    var label: String
    var isOn: Bool
}

@MainActor
final class AppModel: ObservableObject {
    @Published var accessID: String = ""
    @Published var deviceID: String = ""
    @Published var hasSecret: Bool = false
    /// Keychain 读取状态（设置页如实显示，可截图；不含凭据本身）
    @Published var credentialStatus: String = ""

    init() { reloadCredentials() }

    func reloadCredentials() {
        let id = CredentialStore.loadDetailed(key: "accessID")
        let sec = CredentialStore.loadDetailed(key: "accessSecret")
        let dev = CredentialStore.loadDetailed(key: "deviceID")
        accessID = id.value
        deviceID = dev.value
        hasSecret = !sec.value.isEmpty
        var parts = ["Access ID \(CredentialStore.describe(id.status))",
                     "Secret \(CredentialStore.describe(sec.status))",
                     "Device ID \(CredentialStore.describe(dev.status))"]
        let migrated = [id, sec, dev].compactMap(\.migratedFrom)
        if !migrated.isEmpty { parts.append("已从旧条目迁移：\(migrated.joined(separator: "、"))") }
        credentialStatus = parts.joined(separator: "；")
    }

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
    @Published var loadingVideo = false
    private var videoAttempt = 0
    static let videoMaxAttempts = 3
    private var videoSucceeded = false

    @Published var unlockMessage: String = ""
    @Published var unlocking = false


    @Published var alarmEntries: [AlarmEntry] = []
    @Published var alarmMessage: String = ""
    @Published var albumItems: [AlbumItem] = []
    @Published var albumMessage: String = ""
    @Published var tempPasswords: [TempPasswordItem] = []
    @Published var tempPasswordMessage: String = ""
    @Published var members: [MemberItem] = []
    @Published var membersMessage: String = ""
    @Published var scenes: [SceneItem] = []
    @Published var scenesMessage: String = ""
    @Published var lockSettings: [LockSettingItem] = []
    @Published var lockSettingsMessage: String = ""
    @Published var readOnlyStates: [(code: String, label: String, value: String)] = []
    @Published var remoteUnlockTypes: [(type: String, label: String, open: Bool)] = []
    @Published var featureBusy = false

    private var client: TuyaClient? = nil

    var hasCredentials: Bool {
        !accessID.isEmpty && hasSecret && !deviceID.isEmpty
    }

    /// 保存凭据：空字段绝不覆盖已有值；返回结果说明（含状态码）供界面显示。
    @discardableResult
    func saveCredentials(accessID newID: String, secret newSecret: String, deviceID newDevice: String) -> String {
        let id = newID.trimmingCharacters(in: .whitespacesAndNewlines)
        let dev = newDevice.trimmingCharacters(in: .whitespacesAndNewlines)
        let sec = newSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        var notes: [String] = []
        if !id.isEmpty {
            let st = CredentialStore.save(id, key: "accessID")
            if st == errSecSuccess { accessID = id } else { notes.append("Access ID 保存失败：\(CredentialStore.describe(st))") }
        }
        if !dev.isEmpty {
            let st = CredentialStore.save(dev, key: "deviceID")
            if st == errSecSuccess { deviceID = dev } else { notes.append("Device ID 保存失败：\(CredentialStore.describe(st))") }
        }
        if !sec.isEmpty {
            let st = CredentialStore.save(sec, key: "accessSecret")
            if st == errSecSuccess { hasSecret = true } else { notes.append("Secret 保存失败：\(CredentialStore.describe(st))") }
        }
        client = nil
        reloadCredentials()
        return notes.isEmpty ? "已保存。去诊断页跑一键诊断验证。" : notes.joined(separator: "；")
    }

    func clearCredentials() {
        CredentialStore.clearAll()
        accessID = ""; deviceID = ""; hasSecret = false
        client = nil
        reloadCredentials()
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


    /// 门开合状态（DP closed_opened 等，智能生活首页「门已关」同源）。
    var doorStateText: String? {
        for code in ["closed_opened", "door_state", "open_closed", "door_open_state"] {
            guard let dp = dps.first(where: { $0.code == code }) else { continue }
            let v = dp.value.lowercased()
            if v == "closed" || v == "close" || v == "0" { return "门已关" }
            if v == "open" || v == "opened" || v == "1" { return "门已开" }
            return "门状态 \(dp.value)"
        }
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
        // 关锁记录来源（第七版，诊断实测）：door-lock/records 成功，是关锁来源；
        // operate-records 候选路径 1108 不存在，report-logs 28841101 未开通服务包。
        let records = await c.doorLockRecords()
        if records.success {
            entries += Self.parseDoorLockRecords(records)
        }
        if !entries.contains(where: { $0.kind == .lock || $0.kind == .doorClosed }) {
            // 兜底：上报日志（需云项目开通对应服务包，未开通时静默跳过）
            let report = await c.reportLogs()
            if report.success {
                entries += Self.reportLogArray(report).compactMap { Self.parseReportLog($0) }
            }
        }
        entries = Self.dedupeEntries(entries)
        openLogs = Array(entries.sorted { $0.timestamp > $1.timestamp }.prefix(30))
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
        var code = ""
        if let status = item["status"] as? [String: Any] {
            code = status["code"] as? String ?? ""
        } else if let arr = item["status"] as? [[String: Any]] {
            code = arr.first?["code"] as? String ?? ""
        }
        if code.isEmpty { code = (item["code"] as? String) ?? "" }
        let name = (item["unlock_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (item["nick_name"] as? String)
            ?? Self.unlockCodeName(code)
        var timeText = ""
        var ts: Double = 0
        if let t = item["update_time"] as? Double {
            ts = t > 10_000_000_000 ? t / 1000 : t
            timeText = Self.timeText(ts)
        }
        let kind: OpenLogEntry.Kind =
            (code == "lock_record" || code == "lock_local_record"
             || code == "close_record") ? .lock : .unlock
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

        add("8. WebRTC 配置", await c.webrtcConfigs())

        let diagUID = await c.ensureUID()
        var hls = await c.allocateStream(type: "hls", withUID: true)
        var hlsVariant = "带 uid（官方 HLS 文档写法）"
        if !hls.success {
            let fallback = await c.allocateStream(type: "hls")
            if fallback.success { hls = fallback; hlsVariant = "无 uid（带 uid 失败后兜底）" }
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
        await addFeatureProbe(c: c, items: &items)
        await addEventVideoProbe(c: c, items: &items)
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
        } else if report.code == 28841101 {
            lines.append("上报日志未开通：28841101 此 API 未开通，无权限。需在涂鸦开发者平台给「小智门锁」云项目开通对应服务包；关锁记录已改走 door-lock/records，不开通也不影响。")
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

    // MARK: - 视频（第十三版精简：只留 RTSP 无 uid Digest 一条路）
    //
    // 实测结论：HLS 无 uid 恒黑帧、带 uid 恒 115001、本锁无可下发唤醒 DP，
    // 只有 RTSP 无 uid Digest 能读画面（第十版亮度 68.9、第十一版招3 亮度
    // 70.5）。第十一版 bug：招3 已出图后旧的卡住/黑帧回调又触发招4，
    // 把画面弄没。第十三版删掉其余招式，只做这一条：15 秒没解出帧就
    // 重新 allocate 重试（type 大小写交替，视为同一路），最多 3 次；
    // 一旦亮度确认出图立即锁定，绝不再重试/换招。

    func loadVideo() async {
        videoAttempt = 0
        videoSucceeded = false
        videoDiag = []
        await runVideoAttempt()
    }

    /// 15 秒没解出帧/黑帧时 DisplayBox 回调：重新 allocate 重试（有上限）。
    /// 已出图则直接忽略——出图后绝不换招（第十一版 bug 修复）。
    func videoNeedsNextAttempt(reason: String) {
        guard !videoSucceeded, !loadingVideo else { return }
        if videoAttempt >= Self.videoMaxAttempts {
            videoDiag.append("重试 \(Self.videoMaxAttempts) 次仍无画面（\(reason)）。把诊断整块截图。")
            videoMessage = "重试 \(Self.videoMaxAttempts) 次仍无画面，诊断整块截图发我。"
            return
        }
        videoDiag.append("本次无画面（\(reason)），重新取流重试…")
        Task { await runVideoAttempt() }
    }

    func videoBrightnessOK(avg: Double) {
        guard !videoSucceeded else { return }
        videoSucceeded = true
        videoDiag.append("亮度探针：平均亮度 \(String(format: "%.1f", avg))/255，猫眼出图（第 \(videoAttempt) 次取流），不再重试。")
        videoMessage = "猫眼画面已出。"
    }

    private func runVideoAttempt() async {
        guard let c = makeClient() else {
            videoMessage = "还没填凭据，先去设置页填写"
            return
        }
        guard !videoSucceeded else { return }
        videoAttempt += 1
        let attempt = videoAttempt
        loadingVideo = true
        defer { loadingVideo = false }
        hlsURL = nil
        var lines = videoDiag
        lines.append("—— 第 \(attempt)/\(Self.videoMaxAttempts) 次取流（RTSP 无 uid）——")
        videoDiag = lines
        func log(_ line: String) { lines.append(line); videoDiag = lines }

        // type 大小写两版官方文档不一，交替重试，同一条路
        let type = attempt % 2 == 1 ? "rtsp" : "RTSP"
        let res = await c.allocateStream(type: type, withUID: false)
        guard res.success, let result = res.result as? [String: Any],
              let urlStr = result["url"] as? String, let url = URL(string: urlStr) else {
            log("RTSP 取流：失败（\(res.summaryLine)）")
            videoMessage = "取流失败\(attempt < Self.videoMaxAttempts ? "，自动重试…" : "，看诊断行。")"
            if attempt < Self.videoMaxAttempts {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                Task { await runVideoAttempt() }
            }
            return
        }
        log("RTSP 取流：成功（\(url.scheme ?? "?")://\(url.host ?? "?"):\(url.port ?? -1)，Digest 鉴权）")
        log("播放方式：RTSP/RTP 拉取+VT 硬解显示（第十三版，AAC 未播）")
        hlsURL = url
        hlsGeneration += 1
        videoMessage = "已取到地址，解码中…"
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
    // MARK: - 功能（记录/相册/临时密码/成员/联动/锁设置）（记录/相册/临时密码/成员/联动/锁设置）

    static func operateRecordPaths(deviceID: String) -> [String] {
        ["/v1.0/devices/\(deviceID)/door-lock/operate-records",
         "/v1.0/smart-lock/devices/\(deviceID)/operate-records"]
    }

    /// operateRecords 返回解析：兼容 records/list/operateRecordVOList 与 snake/camel 字段。
    static func parseOperateRecords(_ r: APIResult) -> [OpenLogEntry] {
        var arr: [[String: Any]] = []
        if let dict = r.result as? [String: Any] {
            for key in ["records", "list", "operate_record_list", "operateRecordVOList", "logs"] {
                if let a = dict[key] as? [[String: Any]] { arr = a; break }
            }
        } else if let a = r.result as? [[String: Any]] { arr = a }
        return arr.compactMap { item in
            let category = (item["log_category"] as? String)
                ?? (item["logCategory"] as? String) ?? ""
            var ts: Double = 0
            if let t = (item["time"] as? Double) ?? (item["gmt_create"] as? Double) {
                ts = t > 10_000_000_000 ? t / 1000 : t
            }
            let unlockName = (item["unlock_name"] as? String)
                ?? (item["unlockName"] as? String) ?? ""
            let userName = (item["user_name"] as? String)
                ?? (item["userName"] as? String) ?? ""
            switch category {
            case "close_record":
                return OpenLogEntry(title: unlockName.isEmpty ? "关锁" : unlockName,
                                    timeText: timeText(ts), code: "close_record",
                                    kind: .lock, timestamp: ts)
            case "unlock_record":
                let title = !unlockName.isEmpty ? unlockName
                    : (!userName.isEmpty ? "\(userName)开门" : "开门")
                return OpenLogEntry(title: title, timeText: timeText(ts),
                                    code: "unlock_record", kind: .unlock, timestamp: ts)
            default:
                return nil
            }
        }
    }

    /// door-lock/records 解析（第七版关锁主来源，诊断实测成功）。
    /// result.records[]：gmt_create 时间、unlock_name/user_name、dps 列表
    /// （元素 {code,value} 或 {dpCode: value} 两种形态都兼容）、record_type。
    static func parseDoorLockRecords(_ r: APIResult) -> [OpenLogEntry] {
        var arr: [[String: Any]] = []
        if let dict = r.result as? [String: Any] {
            arr = (dict["records"] as? [[String: Any]])
                ?? (dict["list"] as? [[String: Any]])
                ?? (dict["logs"] as? [[String: Any]]) ?? []
        } else if let a = r.result as? [[String: Any]] { arr = a }
        return arr.flatMap { item -> [OpenLogEntry] in
            var ts: Double = 0
            for key in ["gmt_create", "update_time", "create_time", "time", "gmtCreate"] {
                if let t = item[key] as? Double { ts = t; break }
                if let t = item[key] as? String, let v = Double(t) { ts = v; break }
            }
            if ts > 10_000_000_000 { ts /= 1000 }
            let unlockName = (item["unlock_name"] as? String)
                ?? (item["unlockName"] as? String) ?? ""
            let userName = (item["user_name"] as? String)
                ?? (item["userName"] as? String)
                ?? (item["nick_name"] as? String) ?? ""
            var dps: [(code: String, value: String)] = []
            if let list = item["dps"] as? [[String: Any]] {
                for d in list {
                    if let code = (d["code"] as? String) ?? (d["dp_code"] as? String)
                        ?? (d["dpCode"] as? String) {
                        dps.append((code, d["value"].map { String(describing: $0) } ?? ""))
                    } else {
                        for (k, v) in d { dps.append((k, String(describing: v))) }
                    }
                }
            } else if let dict = item["dps"] as? [String: Any] {
                for (k, v) in dict { dps.append((k, String(describing: v))) }
            }
            if dps.isEmpty, let status = item["status"] as? [[String: Any]] {
                for d in status {
                    if let code = d["code"] as? String {
                        dps.append((code, d["value"].map { String(describing: $0) } ?? ""))
                    }
                }
            }
            return dps.compactMap { dp in
                switch dp.code {
                case "lock_record", "lock_local_record", "close_record":
                    return OpenLogEntry(title: "关锁", timeText: timeText(ts),
                                        code: dp.code, kind: .lock, timestamp: ts)
                case "closed_opened", "door_state", "open_closed":
                    let v = dp.value.lowercased()
                    if v == "closed" || v == "close" {
                        return OpenLogEntry(title: "门已关", timeText: timeText(ts),
                                            code: dp.code, kind: .doorClosed, timestamp: ts)
                    }
                    if v == "open" || v == "opened" {
                        return OpenLogEntry(title: "门已开", timeText: timeText(ts),
                                            code: dp.code, kind: .doorOpened, timestamp: ts)
                    }
                    return nil
                default:
                    guard dp.code.hasPrefix("unlock_") || dp.code == "open_inside" else {
                        return nil
                    }
                    let title = !unlockName.isEmpty ? unlockName
                        : (!userName.isEmpty ? userName : unlockCodeName(dp.code))
                    return OpenLogEntry(title: title, timeText: timeText(ts),
                                        code: dp.code, kind: .unlock, timestamp: ts)
                }
            }
        }
    }

    /// 记录去重：同类事件 2 分钟内只留一条（records 与 open-logs 会重复报开门）。
    static func dedupeEntries(_ entries: [OpenLogEntry]) -> [OpenLogEntry] {
        var seen = Set<String>()
        var out: [OpenLogEntry] = []
        for e in entries.sorted(by: { $0.timestamp > $1.timestamp }) {
            let family = e.kind == .unlock ? "unlock" : "lock"
            let key = "\(family)-\(Int(e.timestamp / 120))"
            if seen.contains(key) { continue }
            seen.insert(key)
            out.append(e)
        }
        return out
    }

    static func alarmName(code: String, value: String) -> (String, String) {
        switch code {
        case "doorbell": return ("门铃呼叫", "有人按门铃")
        case "hijack": return ("劫持告警", value)
        case "alarm_lock":
            let map = ["wrong_fingerprint": "指纹试错", "wrong_password": "密码试错",
                       "wrong_card": "刷卡试错", "wrong_face": "人脸试错",
                       "lock_pick": "撬锁告警", "tongue_out": "锁舌异常",
                       "door_not_closed": "门未关好", "low_battery": "低电量"]
            return (map[value] ?? "门锁告警", value)
        case "closed_opened": return ("门开合变化", value)
        default:
            if code.contains("battery") { return ("电量告警", value) }
            if code.contains("doorbell") { return ("门铃", value) }
            return (code, value)
        }
    }

    func loadAlarms() async {
        guard let c = makeClient() else { alarmMessage = "还没填凭据"; return }
        featureBusy = true; defer { featureBusy = false }
        let r = await c.alarmLogs(pageSize: 50)
        guard r.success, let dict = r.result as? [String: Any] else {
            alarmMessage = "告警记录拉取失败：\(r.summaryLine)"; return
        }
        let arr = (dict["records"] as? [[String: Any]])
            ?? (dict["logs"] as? [[String: Any]]) ?? []
        alarmEntries = arr.map { item in
            var code = "", value = ""
            if let st = item["status"] as? [String: Any] {
                code = st["code"] as? String ?? ""
                value = st["value"].map { String(describing: $0) } ?? ""
            } else if let stArr = item["status"] as? [[String: Any]], let st = stArr.first {
                code = st["code"] as? String ?? ""
                value = st["value"].map { String(describing: $0) } ?? ""
            }
            var ts: Double = 0
            if let t = item["update_time"] as? Double {
                ts = t > 10_000_000_000 ? t / 1000 : t
            }
            let (title, detail) = Self.alarmName(code: code, value: value)
            let media = Self.firstMediaInfo(item)
            return AlarmEntry(title: title, detail: detail,
                              timeText: Self.fullTimeText(ts), timestamp: ts,
                              fileURL: media.fileURL, fileKey: media.fileKey,
                              mediaURL: media.mediaURL, mediaKey: media.mediaKey)
        }.sorted { $0.timestamp > $1.timestamp }
        alarmMessage = alarmEntries.isEmpty ? "暂无告警/门铃事件" : ""
    }

    static func fullTimeText(_ seconds: Double) -> String {
        guard seconds > 0 else { return "" }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        return fmt.string(from: Date(timeIntervalSince1970: seconds))
    }

    static func albumEventName(_ type: Int) -> String {
        let map = [0: "防撬告警", 1: "远程开门请求", 2: "指纹试错", 3: "密码试错",
                   4: "刷卡试错", 5: "人脸试错", 6: "掌纹试错", 7: "指静脉试错",
                   8: "指纹开门", 9: "密码开门", 10: "刷卡开门", 11: "人脸开门",
                   12: "掌纹开门", 13: "指静脉开门", 14: "临时密码开门",
                   15: "动态密码开门", 16: "远程开门", 17: "临时密码上报",
                   18: "门铃", 19: "劫持告警", 20: "低电报警", 21: "钥匙插入报警",
                   22: "高温报警", 23: "门铃+远程开门", 24: "有人停留",
                   25: "门锁被破坏", 26: "特殊指纹开锁", 27: "布防模式下开锁",
                   28: "遥控开门"]
        // 4106/4109 等大数值不在官方事件表内，如实标注不猜含义
        return map[type] ?? "门锁事件（类型 \(type)）"
    }

    // MARK: - 事件视频（相册封面 + 日志媒体匹配）
    //
    // 官方核实（2026-12-30）：
    // ① albums-media 请求参数只有 device_id（无日期/分页/type），返回
    //    albumList[].mediaPath/mediaKey/mediaBucket + orderCode 套餐；
    //    旧事件 mediaPath 为空只有封面；2026-12-30 新事件已带视频。
    // ② open-logs/alarm-logs（v1.1，show_media_info=true）返回
    //    media_infos[].media_url（视频全路径）/media_key —— 第十一版解析
    //    并按时间与相册事件匹配合并，详情页解密播放。
    // ③ 云存储 HLS 回放 GET storage/stream/hls 的 callback 为必填：
    //    需公网回调服务 {callback}/api/cloud/key 取解密 Key，纯手机
    //    App 无公网回调，此路仍断（timeline 只给片段时段，无播放地址）。

    struct MediaInfo {
        var fileURL = ""; var fileKey = ""
        var mediaURL = ""; var mediaKey = ""
        var hasVideo: Bool { !mediaURL.isEmpty }
    }

    /// 一条日志记录的 media_infos/media_info_list 首项（字段名多变体兼容）。
    static func firstMediaInfo(_ item: [String: Any]) -> MediaInfo {
        let arr = (item["media_infos"] as? [[String: Any]])
            ?? (item["mediaInfos"] as? [[String: Any]])
            ?? (item["media_info_list"] as? [[String: Any]])
            ?? (item["mediaInfoList"] as? [[String: Any]]) ?? []
        guard let m = arr.first else { return MediaInfo() }
        func str(_ keys: [String]) -> String {
            for k in keys { if let v = m[k] as? String, !v.isEmpty { return v } }
            return ""
        }
        return MediaInfo(
            fileURL: str(["file_url", "fileUrl"]),
            fileKey: str(["file_key", "fileKey"]),
            mediaURL: str(["media_url", "mediaUrl", "media_path", "mediaPath"]),
            mediaKey: str(["media_key", "mediaKey"]))
    }

    /// 日志结果里带视频的媒体条目（时间戳 + 来源），供相册匹配。
    static func logMediaEntries(_ r: APIResult, source: String)
        -> [(ts: Double, media: MediaInfo, source: String)] {
        guard r.success, let dict = r.result as? [String: Any] else { return [] }
        let arr = (dict["logs"] as? [[String: Any]])
            ?? (dict["records"] as? [[String: Any]]) ?? []
        return arr.compactMap { item in
            let media = firstMediaInfo(item)
            guard media.hasVideo else { return nil }
            var ts = (item["update_time"] as? Double)
                ?? (item["gmt_create"] as? Double) ?? 0
            if ts > 10_000_000_000 { ts /= 1000 }
            guard ts > 0 else { return nil }
            return (ts, media, source)
        }
    }

    static func fileIDText(_ item: [String: Any]) -> String {
        if let v = item["file_id"] as? String ?? item["fileId"] as? String { return v }
        if let v = item["file_id"] as? Double ?? item["fileId"] as? Double {
            return String(Int64(v))
        }
        return ""
    }

    func loadAlbums() async {
        guard let c = makeClient() else { albumMessage = "还没填凭据"; return }
        featureBusy = true; defer { featureBusy = false }
        let r = await c.doorLockAlbums()
        guard r.success, let dict = r.result as? [String: Any] else {
            albumMessage = "相册拉取失败：\(r.summaryLine)"; return
        }
        let arr = (dict["albumList"] as? [[String: Any]])
            ?? (dict["album_list"] as? [[String: Any]]) ?? []
        var items = arr.map { item -> AlbumItem in
            let type = (item["eventType"] as? Int) ?? (item["event_type"] as? Int) ?? -1
            var ts = (item["uploadTime"] as? Double) ?? (item["upload_time"] as? Double) ?? 0
            if ts > 10_000_000_000 { ts /= 1000 }
            let mediaPath = (item["mediaPath"] as? String)
                ?? (item["media_path"] as? String)
                ?? (item["mediaUrl"] as? String)
                ?? (item["media_url"] as? String) ?? ""
            return AlbumItem(eventType: type, typeName: Self.albumEventName(type),
                             timeText: Self.fullTimeText(ts), timestamp: ts,
                             fileURL: (item["fileUrl"] as? String)
                                 ?? (item["file_url"] as? String) ?? "",
                             fileKey: (item["fileKey"] as? String)
                                 ?? (item["file_key"] as? String) ?? "",
                             mediaPath: mediaPath,
                             mediaKey: (item["mediaKey"] as? String)
                                 ?? (item["media_key"] as? String) ?? "",
                             mediaBucket: (item["mediaBucket"] as? String)
                                 ?? (item["media_bucket"] as? String)
                                 ?? (item["bucket"] as? String) ?? "",
                             fileBucket: (item["fileBucket"] as? String)
                                 ?? (item["file_bucket"] as? String)
                                 ?? (item["bucket"] as? String) ?? "",
                             filePath: (item["filePath"] as? String)
                                 ?? (item["file_path"] as? String) ?? "",
                             angle: (item["angle"] as? Int) ?? 90,
                             mediaSource: mediaPath.isEmpty ? "" : "相册",
                             fieldDiag: Self.maskedFieldDiag(item, title: "相册条目"),
                             extraKeys: Self.keyCandidates(from: item, prefix: "相册"),
                             fileID: Self.fileIDText(item))
        }.sorted { $0.timestamp > $1.timestamp }

        // 路②：open-logs/alarm-logs media_infos 按时间就近匹配（±10 分钟）
        if items.contains(where: { $0.mediaPath.isEmpty }) {
            var pool: [(ts: Double, media: MediaInfo, source: String)] = []
            pool += Self.logMediaEntries(await c.openLogs(pageSize: 50),
                                         source: "开门记录")
            pool += Self.logMediaEntries(await c.alarmLogs(pageSize: 50),
                                         source: "告警记录")
            for i in items.indices where items[i].mediaPath.isEmpty {
                let best = pool.min {
                    abs($0.ts - items[i].timestamp) < abs($1.ts - items[i].timestamp)
                }
                if let best, abs(best.ts - items[i].timestamp) <= 600 {
                    items[i].mediaPath = best.media.mediaURL
                    items[i].mediaKey = best.media.mediaKey
                    items[i].mediaSource = best.source
                }
            }
        }
        albumItems = items
        if items.isEmpty {
            albumMessage = "相册暂无事件。"
        } else {
            albumMessage = ""
        }
    }


    // MARK: - 第二十八版 媒体字段诊断（打码）与密钥候选
    // 官方小程序文档确认：ipc-player startMessageVideoPlay 的 encryptKey
    // 就是相册/日志记录的 mediaKey，不是 localKey。本版把各接口返回的
    // 全部字段名+值长打码列出，找未用字段；密钥类未用字段与设备
    // localKey 一并加入严格验证探针，命中与否以真机为准。

    static func maskedValueDesc(_ v: Any) -> String {
        switch v {
        case let str as String:
            let hex = !str.isEmpty && str.allSatisfy { $0.isHexDigit }
            let b64 = str.count % 4 == 0 && str.allSatisfy {
                $0.isLetter || $0.isNumber || $0 == "+" || $0 == "/" || $0 == "=" }
            let cls = hex ? "hex" : (b64 ? "b64样" : "文本")
            return "String长\(str.count)/\(cls)"
        case let n as NSNumber:
            // Bool 在 JSON 里也是 NSNumber，objCType c/B 为布尔
            let t = String(cString: n.objCType)
            return (t == "c" || t == "B") ? "Bool=\(n.boolValue)" : "Number=\(n)"
        case let arr as [Any]:
            var d = "Array[\(arr.count)]"
            if let first = arr.first as? [String: Any] {
                d += "首项字段{\(first.keys.sorted().joined(separator: ","))}"
            }
            return d
        case let dict as [String: Any]:
            return "Dict{\(dict.keys.sorted().joined(separator: ","))}"
        case is NSNull:
            return "null"
        default:
            return "\(type(of: v))"
        }
    }

    static func maskedFieldDiag(_ dict: [String: Any], title: String) -> String {
        let lines = dict.keys.sorted().map { "\($0):\(maskedValueDesc(dict[$0]!))" }
        return "\(title)字段[\(dict.count)] " + lines.joined(separator: "；")
    }

    /// 未用密钥类字段候选：字段名含 key/secret/encrypt，或长 16/24/32
    /// 的字母数字串；排除已知已用/非密钥字段。值本身不进诊断。
    static func keyCandidates(from dict: [String: Any], prefix: String)
        -> [(name: String, value: String)] {
        let known: Set<String> = ["mediakey", "media_key", "filekey", "file_key",
            "mediapath", "media_path", "mediaurl", "media_url", "fileurl",
            "file_url", "filepath", "file_path", "mediabucket", "media_bucket",
            "filebucket", "file_bucket", "bucket", "deviceid", "device_id",
            "id", "uid", "name", "code", "type", "eventtype", "event_type"]
        var out: [(name: String, value: String)] = []
        for (k, v) in dict.sorted(by: { $0.key < $1.key }) {
            guard let str = v as? String, !str.isEmpty,
                  !known.contains(k.lowercased()) else { continue }
            let lk = k.lowercased()
            let keyish = lk.contains("key") || lk.contains("secret")
                || lk.contains("encrypt") || lk.contains("token")
            let sized = [16, 24, 32].contains(str.count)
                && str.allSatisfy { $0.isLetter || $0.isNumber }
            if keyish || sized { out.append(("\(prefix).\(k)", str)) }
            if out.count >= 8 { break }
        }
        return out
    }

    /// 开门/告警日志媒体字段诊断 + localKey 候选（播放前调用）。
    func mediaKeyDiagnostics(for item: AlbumItem) async
        -> (diag: String, extraKeys: [(name: String, value: String)]) {
        guard let c = makeClient() else { return ("", []) }
        var lines: [String] = []
        var extra: [(name: String, value: String)] = []
        for (source, r) in [("开门记录", await c.openLogs(pageSize: 50)),
                            ("告警记录", await c.alarmLogs(pageSize: 50))] {
            guard r.success, let dict = r.result as? [String: Any] else {
                lines.append("\(source)拉取失败：\(r.summaryLine)"); continue
            }
            lines.append(Self.maskedFieldDiag(dict, title: "\(source)result"))
            let arr = (dict["logs"] as? [[String: Any]])
                ?? (dict["records"] as? [[String: Any]]) ?? []
            // 与事件时间最近的一条记录
            var best: [String: Any]? = nil; var bestDiff = Double.greatestFiniteMagnitude
            for rec in arr {
                var ts = (rec["update_time"] as? Double)
                    ?? (rec["gmt_create"] as? Double) ?? 0
                if ts > 10_000_000_000 { ts /= 1000 }
                if ts > 0, abs(ts - item.timestamp) < bestDiff {
                    bestDiff = abs(ts - item.timestamp); best = rec
                }
            }
            guard let rec = best else { lines.append("\(source)无记录"); continue }
            lines.append(Self.maskedFieldDiag(rec, title: "\(source)最近条(差\(Int(bestDiff))秒)"))
            extra += Self.keyCandidates(from: rec, prefix: source)
            let mediaArr = (rec["media_infos"] as? [[String: Any]])
                ?? (rec["mediaInfos"] as? [[String: Any]])
                ?? (rec["media_info_list"] as? [[String: Any]]) ?? []
            if let m = mediaArr.first {
                lines.append(Self.maskedFieldDiag(m, title: "\(source)media_infos首项"))
                extra += Self.keyCandidates(from: m, prefix: "\(source)媒体")
                // 日志 media_key 与相册 mediaKey 是否一致（只比对不显示）
                let logKey = (m["media_key"] as? String) ?? (m["mediaKey"] as? String) ?? ""
                if !logKey.isEmpty {
                    lines.append("\(source)media_key长\(logKey.count)，与相册mediaKey\(logKey == item.mediaKey ? "相同" : "不同")")
                    if logKey != item.mediaKey {
                        extra.append(("\(source)media_key", logKey))
                    }
                }
            } else {
                lines.append("\(source)最近条无 media_infos")
            }
        }
        // 设备 localKey（官方：GET /v1.0/devices/{id} 可取，用于密码加解密；
        // 是否也是帧解密密钥未证实，加入探针）
        let dev = await c.deviceDetailV1()
        if dev.success, let d = dev.result as? [String: Any] {
            lines.append(Self.maskedFieldDiag(d, title: "设备信息result"))
            for k in ["local_key", "localKey"] {
                if let v = d[k] as? String, !v.isEmpty {
                    extra.append(("localKey(设备信息)", v)); break
                }
            }
        } else {
            lines.append("设备信息拉取失败：\(dev.summaryLine)")
        }
        // 去重（同值只留首个）
        var seen = Set<String>(); var uniq: [(name: String, value: String)] = []
        for e in extra where !seen.contains(e.value) && e.value != item.mediaKey
            && e.value != item.fileKey {
            seen.insert(e.value); uniq.append(e)
        }
        lines.append("新增密钥候选[\(uniq.count)]：" +
            (uniq.isEmpty ? "无" : uniq.map { "\($0.name)长\($0.value.count)" }
                .joined(separator: "、")))
        return (lines.joined(separator: "\n"), uniq)
    }

    /// 第二十版：播放事件视频前重拉 albums-media，按时间+类型匹配
    /// 同一事件，拿最新 mediaPath/mediaKey/mediaBucket（签名可能过期）。
    func refreshAlbumVideo(for item: AlbumItem) async -> AlbumItem? {
        guard let c = makeClient() else { return nil }
        let r = await c.doorLockAlbums()
        guard r.success, let dict = r.result as? [String: Any] else { return nil }
        let arr = (dict["albumList"] as? [[String: Any]])
            ?? (dict["album_list"] as? [[String: Any]]) ?? []
        var best: AlbumItem? = nil
        var bestDiff = Double.greatestFiniteMagnitude
        for entry in arr {
            var ts = (entry["uploadTime"] as? Double)
                ?? (entry["upload_time"] as? Double) ?? 0
            if ts > 10_000_000_000 { ts /= 1000 }
            let mediaPath = (entry["mediaPath"] as? String)
                ?? (entry["media_path"] as? String)
                ?? (entry["mediaUrl"] as? String)
                ?? (entry["media_url"] as? String) ?? ""
            guard !mediaPath.isEmpty else { continue }
            let diff = abs(ts - item.timestamp)
            if diff < bestDiff {
                bestDiff = diff
                var fresh = item
                fresh.mediaPath = mediaPath
                fresh.mediaKey = (entry["mediaKey"] as? String)
                    ?? (entry["media_key"] as? String) ?? item.mediaKey
                fresh.mediaBucket = (entry["mediaBucket"] as? String)
                    ?? (entry["media_bucket"] as? String)
                    ?? (entry["bucket"] as? String) ?? item.mediaBucket
                if let fu = (entry["fileUrl"] as? String) ?? (entry["file_url"] as? String),
                   !fu.isEmpty { fresh.fileURL = fu }
                fresh.fileBucket = (entry["fileBucket"] as? String)
                    ?? (entry["file_bucket"] as? String)
                    ?? (entry["bucket"] as? String) ?? item.fileBucket
                fresh.filePath = (entry["filePath"] as? String)
                    ?? (entry["file_path"] as? String) ?? item.filePath
                fresh.fieldDiag = Self.maskedFieldDiag(dict, title: "相册result")
                    + "\n" + Self.maskedFieldDiag(entry, title: "相册条目")
                fresh.extraKeys = Self.keyCandidates(from: entry, prefix: "相册")
                let fid = Self.fileIDText(entry)
                if !fid.isEmpty { fresh.fileID = fid }
                best = fresh
            }
        }
        // 时间差太远视为不是同一事件，不冒用
        return bestDiff <= 600 ? best : nil
    }

    /// 第二十三版：官方 door-lock/media/url 换签名 media_url。
    /// bucket/file_path 相册未必直给，从封面 URL 推导候选逐个试；
    /// 成功返回签名地址，失败返回逐候选错误码（界面折叠显示）。
    func signedAlbumVideoURL(for item: AlbumItem) async -> (url: URL?, diag: String) {
        guard let c = makeClient() else { return (nil, "还没填凭据") }
        let cover = URL(string: item.fileURL)
        let host = cover?.host ?? ""
        let hostBucket = host.components(separatedBy: ".cos.").first ?? host
        var buckets: [String] = []
        for b in [item.fileBucket, item.mediaBucket, hostBucket, host]
        where !b.isEmpty && !buckets.contains(b) { buckets.append(b) }
        var paths: [String] = []
        let coverPath = cover?.path ?? ""
        for p in [item.filePath, coverPath,
                  String(coverPath.drop(while: { $0 == "/" }))]
        where !p.isEmpty && !paths.contains(p) { paths.append(p) }
        if buckets.isEmpty { buckets = [item.mediaBucket] }
        if paths.isEmpty { paths = [item.mediaPath] }
        var lines: [String] = []
        // 第二十三版：1004 是签名拼法问题，逐拼法试；首选线上编码/签名原始值
        // （服务端按解码后 query 验签）。某拼法返回非 1004 即签名已过，不再换拼法。
        let styles: [TuyaClient.QuerySignStyle] =
            [.encodedWireRawSign, .rawWireRawSign, .encodedWireEncodedSign]
        for style in styles {
            var signPassed = false
            for bucket in buckets {
                for path in paths {
                    let r = await c.doorLockMediaURL(
                        bucket: bucket, filePath: path,
                        mediaBucket: item.mediaBucket, mediaPath: item.mediaPath,
                        style: style)
                    if r.code != 1004 { signPassed = true }
                    if r.success, let d = r.result as? [String: Any] {
                        let raw = (d["media_url"] as? String)
                            ?? (d["mediaUrl"] as? String) ?? ""
                        if let u = URL(string: raw), raw.hasPrefix("http") {
                            return (u, "官方签名地址已获取（拼法=\(style.label)，host=\(u.host ?? "?")，query=\(u.query == nil ? "无" : "有")）")
                        }
                        lines.append("[\(style.label)] bucket=\(bucket) path段=\(path.split(separator: "/").count)：成功但无 media_url，字段=\(d.keys.sorted().joined(separator: ","))")
                    } else {
                        lines.append("[\(style.label)] bucket=\(bucket) path段=\(path.split(separator: "/").count)：\(r.summaryLine)")
                    }
                }
            }
            if signPassed { break }
        }
        return (nil, lines.joined(separator: "\n"))
    }

    /// 第 17 项：事件视频结论（第十三版精简，只留一条）。
    /// 第十一版探针已证实：相册 3 条带视频 0、open-logs 50 条媒体 0、
    /// alarm-logs 15 条带媒体 1 但无 media_url、云存储 timeline 片段 0，
    /// 云 API 拿不到事件视频。这里只复核相册带视频条数给结论。
    private func addEventVideoProbe(c: TuyaClient, items: inout [DiagItem]) async {
        let r = await c.doorLockAlbums()
        var line: String
        var ok = false
        if r.success, let dict = r.result as? [String: Any] {
            let arr = (dict["albumList"] as? [[String: Any]])
                ?? (dict["album_list"] as? [[String: Any]]) ?? []
            let withMedia = arr.filter {
                !(($0["mediaPath"] as? String) ?? ($0["media_path"] as? String)
                  ?? ($0["mediaUrl"] as? String) ?? "").isEmpty
            }.count
            ok = withMedia > 0
            line = ok
                ? "相册 \(arr.count) 条，带视频 \(withMedia) 条，详情页可播。"
                : "相册 \(arr.count) 条只给封面图；日志 media_infos 与云存储 timeline 此前探针也无视频，云 API 拿不到事件视频，智能生活免费 3 天视频是其 App 权益。"
        } else {
            line = "相册拉取失败：\(r.summaryLine)"
        }
        items.append(DiagItem(name: "17. 事件视频",
                              state: ok ? .ok : .fail,
                              detail: line, json: ""))
        diagItems = items
    }

    func loadTempPasswords() async {
        guard let c = makeClient() else { tempPasswordMessage = "还没填凭据"; return }
        featureBusy = true; defer { featureBusy = false }
        let r = await c.tempPasswords()
        guard r.success else {
            tempPasswordMessage = "临时密码列表失败：\(r.summaryLine)"; return
        }
        var arr: [[String: Any]] = []
        if let a = r.result as? [[String: Any]] { arr = a }
        else if let dict = r.result as? [String: Any],
                let a = (dict["list"] as? [[String: Any]]) ?? (dict["records"] as? [[String: Any]]) { arr = a }
        tempPasswords = arr.map { item in
            let id = item["id"].map { String(describing: $0) } ?? ""
            let phase = item["phase"] as? Int ?? -1
            let phaseText = [0: "已删除", 1: "待下发", 2: "已下发", 3: "待删除/已冻结",
                             7: "下发失败"][phase] ?? "状态 \(phase)"
            let eff = (item["effective_time"] as? Double) ?? 0
            let inv = (item["invalid_time"] as? Double) ?? 0
            return TempPasswordItem(
                id: id,
                name: (item["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "临时密码 \(id)",
                phaseText: phaseText,
                effectiveText: Self.fullTimeText(eff),
                invalidText: Self.fullTimeText(inv))
        }
        tempPasswordMessage = tempPasswords.isEmpty ? "暂无临时密码，点右上角添加" : ""
    }

    func createTempPassword(name: String, password: String, effective: Date,
                            invalid: Date, repeatOn: Bool, weekdays: Set<Int>,
                            dayStartMin: Int, dayEndMin: Int) async -> String {
        guard let c = makeClient() else { return "还没填凭据" }
        featureBusy = true; defer { featureBusy = false }
        var schedule: [[String: Any]]? = nil
        if repeatOn {
            var workingDay = 0
            for d in weekdays { workingDay += [1, 2, 4, 8, 16, 32, 64][d] }
            schedule = [["effective_time": dayStartMin,
                         "invalid_time": dayEndMin,
                         "working_day": workingDay]]
        }
        let r = await c.createTempPassword(
            name: name.isEmpty ? "临时密码" : name, password: password,
            effective: Int(effective.timeIntervalSince1970),
            invalid: Int(invalid.timeIntervalSince1970), schedule: schedule)
        if r.success {
            await loadTempPasswords()
            return "已创建，下发状态看列表（待下发→已下发才算到锁上）"
        }
        return "创建失败：\(r.summaryLine)"
    }

    func deleteTempPassword(_ item: TempPasswordItem) async -> String {
        guard let c = makeClient() else { return "还没填凭据" }
        featureBusy = true; defer { featureBusy = false }
        let r = await c.deleteTempPassword(id: item.id)
        if r.success { await loadTempPasswords(); return "已删除" }
        return "删除失败：\(r.summaryLine)"
    }

    func loadMembers() async {
        guard let c = makeClient() else { membersMessage = "还没填凭据"; return }
        featureBusy = true; defer { featureBusy = false }
        var r = await c.lockUsers()
        if !r.success {
            // 全量 codes 501 时试子集（部分锁不支持掌纹/指静脉 code）
            let subset = await c.lockUsers(
                codes: "unlock_fingerprint,unlock_password,unlock_card,unlock_face")
            if subset.success { r = subset }
        }
        if r.success {
            var arr: [[String: Any]] = []
            if let a = r.result as? [[String: Any]] { arr = a }
            else if let dict = r.result as? [String: Any] {
                arr = ((dict["admin"] as? [[String: Any]]) ?? [])
                    + ((dict["user"] as? [[String: Any]]) ?? [])
                    + ((dict["list"] as? [[String: Any]]) ?? [])
            }
            members = arr.map { item in
                let type = item["user_type"] as? Int ?? -1
                let role = [10: "管理员", 20: "普通成员", 30: "未命名成员",
                            50: "家庭主人"][type] ?? "成员"
                var names: [String] = []
                let detail = (item["unlock_detail"] as? [[String: Any]])
                    ?? (item["unlockDetail"] as? [[String: Any]]) ?? []
                for d in detail {
                    let list = (d["unlock_list"] as? [[String: Any]])
                        ?? (d["unlockList"] as? [[String: Any]]) ?? []
                    for u in list {
                        if let n = (u["unlock_name"] as? String) ?? (u["unlockName"] as? String),
                           !n.isEmpty { names.append(n) }
                    }
                }
                return MemberItem(
                    name: (item["nick_name"] as? String)
                        .flatMap { $0.isEmpty ? nil : $0 } ?? "未命名",
                    roleText: role, unlockNames: names)
            }
            membersMessage = members.isEmpty
                ? "接口通了但没返回成员（指纹等解锁方式可能还没关联成员）" : ""
            return
        }
        // 兜底：家庭成员列表
        let homes = await c.userHomes()
        if homes.success, let arr = homes.result as? [[String: Any]],
           let first = arr.first,
           let homeID = first["home_id"].map({ String(describing: $0) }) {
            let hm = await c.homeMembers(homeID: homeID)
            if hm.success, let list = hm.result as? [[String: Any]] {
                members = list.map { item in
                    MemberItem(name: (item["name"] as? String) ?? "未命名",
                               roleText: (item["admin"] as? Bool) == true ? "管理员" : "家庭成员",
                               unlockNames: [])
                }
                membersMessage = "门锁成员接口失败（\(r.summaryLine)），这里显示家庭成员"
                return
            }
        }
        membersMessage = "云项目暂拿不到成员列表（接口返回 \(r.summaryLine)）。这不是锁的问题：成员与指纹关联请在智能生活里查看/操作，这里保留入口等接口开通后自动显示。"
    }

    func loadScenes() async {
        guard let c = makeClient() else { scenesMessage = "还没填凭据"; return }
        featureBusy = true; defer { featureBusy = false }
        let homes = await c.userHomes()
        guard homes.success, let arr = homes.result as? [[String: Any]], !arr.isEmpty else {
            scenesMessage = "云项目暂无家庭/场景权限（接口返回 \(homes.summaryLine)）。智能联动请先在智能生活里操作；若想在这里用，需在涂鸦开发者平台给「小智门锁」云项目授权全屋智能/场景联动服务包，授权后这里自动显示。"
            return
        }
        var all: [SceneItem] = []
        var errors: [String] = []
        for home in arr {
            guard let homeID = home["home_id"].map({ String(describing: $0) }) else { continue }
            let homeName = home["name"] as? String ?? "家庭"
            let r = await c.scenes(homeID: homeID)
            if r.success, let list = r.result as? [[String: Any]] {
                for sc in list {
                    let sid = (sc["scene_id"] as? String)
                        ?? sc["scene_id"].map { String(describing: $0) } ?? ""
                    let name = (sc["name"] as? String) ?? "场景"
                    if !sid.isEmpty {
                        all.append(SceneItem(id: sid, name: name,
                                             homeID: homeID, homeName: homeName))
                    }
                }
            } else if !r.success {
                errors.append("\(homeName)：\(r.summaryLine)")
            }
        }
        scenes = all
        scenesMessage = all.isEmpty
            ? (errors.isEmpty ? "家庭下暂无手动场景（自动化不在此列）"
                              : "场景列表失败：\(errors.joined(separator: "；"))")
            : ""
    }

    func triggerScene(_ scene: SceneItem) async -> String {
        guard let c = makeClient() else { return "还没填凭据" }
        featureBusy = true; defer { featureBusy = false }
        let r = await c.triggerScene(homeID: scene.homeID, sceneID: scene.id)
        return r.success ? "已触发「\(scene.name)」" : "触发失败：\(r.summaryLine)"
    }

    static let settingLabels: [String: String] = [
        "remote_unlock": "远程开锁", "unlock_remote": "远程开锁",
        "voice_password": "语音密码", "gesture_password": "手势密码",
        "doorbell_notify": "门铃通知", "doorbell_sms": "门铃短信通知",
        "motion_switch": "移动侦测", "pir_switch": "人体感应",
        "night_vision": "夜视", "basic_nightvision": "夜视",
        "record_switch": "录像开关", "snapshot_switch": "抓拍",
        "doorbell_switch": "门铃开关", "volume_switch": "提示音",
        "lock_volume": "锁音量", "auto_lock": "自动上锁",
        "double_lock": "反锁", "beep_switch": "蜂鸣提示",
        "camera_switch": "摄像头开关", "privacy_switch": "隐私模式",
    ]

    func loadLockSettings() async {
        guard let c = makeClient() else { lockSettingsMessage = "还没填凭据"; return }
        featureBusy = true; defer { featureBusy = false }
        var notes: [String] = []
        let remote = await c.remoteUnlocks()
        if remote.success, let arr = remote.result as? [[String: Any]] {
            remoteUnlockTypes = arr.compactMap { item in
                guard let type = item["remote_unlock_type"] as? String else { return nil }
                let label = type == "remoteUnlockWithoutPwd" ? "远程开锁（免密）"
                    : type == "remoteUnlockWithPwd" ? "远程开锁（含密）" : type
                return (type: type, label: label, open: item["open"] as? Bool ?? false)
            }
        } else {
            notes.append("远程开锁方式查询失败：\(remote.summaryLine)")
        }
        let funcs = await c.deviceFunctions()
        let status = await c.deviceStatusDP()
        if status.success, let arr = status.result as? [[String: Any]] { parseDPs(arr) }
        var items: [LockSettingItem] = []
        if funcs.success, let dict = funcs.result as? [String: Any],
           let arr = dict["functions"] as? [[String: Any]] {
            // 状态量绝不做开关：lock_motor_state 等拨动可能触发开锁，只读显示。
            // 指令集里还有 unlock_method_create/delete、temporary_password_creat、
            // remote_no_dp_key、lock_record 等上报/动作型 code，一律不下发。
            let stateCodes: Set<String> = ["lock_motor_state", "closed_opened",
                "door_state", "open_closed", "lock_record", "lock_local_record",
                "device_info", "alarm_lock", "doorbell", "hijack",
                "battery_percentage", "residual_electricity"]
            let settingHints = ["switch", "volume", "night", "record_switch",
                                "snapshot", "motion", "pir", "privacy", "camera",
                                "auto_lock", "beep", "voice", "gesture", "notify",
                                "alarm_reminder", "link_mode"]
            var readonly: [(code: String, label: String, value: String)] = []
            for code in ["lock_motor_state", "closed_opened", "lock_record"] {
                if let dp = dps.first(where: { $0.code == code }) {
                    let label = ["lock_motor_state": "锁电机状态",
                                 "closed_opened": "门开合状态",
                                 "lock_record": "最近关锁上报"][code] ?? code
                    readonly.append((code: code, label: label, value: dp.value))
                }
            }
            readOnlyStates = readonly
            for f in arr {
                guard let code = f["code"] as? String,
                      (f["type"] as? String) == "Boolean" else { continue }
                if stateCodes.contains(code) || code.hasPrefix("unlock_")
                    || code.contains("remote_no") || code.hasSuffix("_w")
                    || code.contains("method") || code.contains("password")
                    || code.contains("synch") || code.contains("key") { continue }
                guard Self.settingLabels[code] != nil
                        || settingHints.contains(where: { code.contains($0) })
                else { continue }
                let current = dps.first { $0.code == code }?.value.lowercased()
                items.append(LockSettingItem(
                    code: code,
                    label: (f["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                        ?? Self.settingLabels[code] ?? code,
                    isOn: current == "true" || current == "1"))
            }
        } else {
            notes.append("指令集查询失败：\(funcs.summaryLine)")
        }
        lockSettings = items
        if items.isEmpty {
            notes.append("摄像头设置/语音密码/手势密码/门铃短信等未在指令集里出现，云 API 未开放，只能在智能生活里改")
        }
        lockSettingsMessage = notes.joined(separator: "\n")
    }

    func setLockSetting(_ item: LockSettingItem, on: Bool) async -> String {
        // 安全闸：状态/动作型 code 永不下发（lock_motor_state 拨动可能开锁）
        let blocked = ["lock_motor_state", "lock_record", "lock_local_record",
                       "closed_opened", "door_state"]
        guard !blocked.contains(item.code), !item.code.hasPrefix("unlock_") else {
            return "「\(item.label)」是状态量，只读显示，不下发指令"
        }
        guard let c = makeClient() else { return "还没填凭据" }
        featureBusy = true; defer { featureBusy = false }
        let r = await c.sendCommand(code: item.code, value: on)
        if r.success {
            if let idx = lockSettings.firstIndex(where: { $0.code == item.code }) {
                lockSettings[idx].isOn = on
            }
            return "已下发「\(item.label)」\(on ? "开" : "关")，以锁实际状态为准"
        }
        return "下发失败：\(r.summaryLine)"
    }

    func setRemoteUnlock(type: String, open: Bool) async -> String {
        guard let c = makeClient() else { return "还没填凭据" }
        featureBusy = true; defer { featureBusy = false }
        let r = await c.remoteUnlockConfig(type: type, open: open)
        if r.success {
            if let idx = remoteUnlockTypes.firstIndex(where: { $0.type == type }) {
                remoteUnlockTypes[idx].open = open
            }
            return "远程开锁已\(open ? "开启" : "关闭")"
        }
        return "设置失败：\(r.summaryLine)"
    }

    /// 第 16 项：功能接口探针（关锁来源/成员/家庭/场景/指令集可用性）。
    private func addFeatureProbe(c: TuyaClient, items: inout [DiagItem]) async {
        var lines: [String] = []
        for path in Self.operateRecordPaths(deviceID: c.deviceID) {
            let r = await c.operateRecords(path: path)
            if r.success {
                let parsed = Self.parseOperateRecords(r)
                let close = parsed.filter { $0.kind == .lock }.count
                lines.append("operate-records \(path.components(separatedBy: "/").dropLast(1).last ?? "")：成功，解析 \(parsed.count) 条，关锁 \(close) 条")
            } else {
                lines.append("operate-records 候选路径失败：\(r.summaryLine)")
            }
        }
        let records = await c.doorLockRecords()
        if records.success {
            let parsed = Self.parseDoorLockRecords(records)
            let locks = parsed.filter { $0.kind == .lock || $0.kind == .doorClosed }.count
            var dist: [String: Int] = [:]
            for e in parsed { dist[e.code, default: 0] += 1 }
            let distText = dist.sorted { $0.value > $1.value }
                .map { "\($0.key)×\($0.value)" }.joined(separator: "，")
            lines.append("door-lock/records：成功，解析 \(parsed.count) 条，关锁 \(locks) 条；code 分布：\(distText.isEmpty ? "无" : distText)")
        } else {
            lines.append("door-lock/records：\(records.summaryLine)")
        }
        let users = await c.lockUsers()
        lines.append("门锁成员 users：\(users.summaryLine)")
        let homes = await c.userHomes()
        lines.append("家庭列表 homes：\(homes.summaryLine)")
        let funcs = await c.deviceFunctions()
        if funcs.success, let dict = funcs.result as? [String: Any],
           let arr = dict["functions"] as? [[String: Any]] {
            let codes = arr.compactMap { $0["code"] as? String }.joined(separator: ",")
            lines.append("指令集 functions：成功，可下发 code：\(codes)")
        } else {
            lines.append("指令集 functions：\(funcs.summaryLine)")
        }
        let temp = await c.tempPasswords()
        lines.append("临时密码列表：\(temp.summaryLine)")
        items.append(DiagItem(name: "16. 功能接口探针（关锁/成员/场景/指令集）",
                              state: .ok, detail: lines.joined(separator: "\n"), json: ""))
        diagItems = items
    }

}
