import SwiftUI
import AVKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("门锁", systemImage: "lock.fill") }
            VideoView()
                .tabItem { Label("视频", systemImage: "video.fill") }
            DiagView()
                .tabItem { Label("诊断", systemImage: "stethoscope") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
        }
        .tint(.orange)
    }
}

// MARK: - 首页

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var showUnlockConfirm1 = false
    @State private var showUnlockConfirm2 = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    statusCard
                    unlockCard
                    logsCard
                    if !model.dps.isEmpty { dpCard }
                    if !model.homeMessage.isEmpty {
                        Text(model.homeMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
            }
            .navigationTitle("小智门锁")
            .toolbar {
                Button {
                    Task { await model.refreshHome() }
                } label: {
                    if model.loadingHome { ProgressView() }
                    else { Image(systemName: "arrow.clockwise") }
                }
            }
            .task { if model.hasCredentials { await model.refreshHome() } }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "lock.shield.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading) {
                    Text(model.deviceName.isEmpty ? "九邻 S18FV" : model.deviceName)
                        .font(.title3.bold())
                    Text([model.productName, model.category]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if let online = model.isOnline {
                    Label(online ? "在线" : "离线",
                          systemImage: online ? "wifi" : "wifi.slash")
                        .font(.subheadline.bold())
                        .foregroundStyle(online ? .green : .red)
                }
            }
            if let battery = model.batteryText {
                Label("电量 \(battery)", systemImage: "battery.75percent")
                    .font(.subheadline)
            }
            if !model.hasCredentials {
                Text("还没填凭据，去设置页填 Access ID / Secret / Device ID 后点右上角刷新。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var unlockCard: some View {
        VStack(spacing: 10) {
            Button(role: .destructive) {
                showUnlockConfirm1 = true
            } label: {
                Label(model.unlocking ? "开锁中…" : "远程开锁",
                      systemImage: "lock.open.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(!model.hasCredentials || model.unlocking)
            Text("官方免密开门接口，需二次确认，绝不自动开锁。指令受理不等于已开，以锁实际动作和开门记录为准。")
                .font(.caption).foregroundStyle(.secondary)
            if !model.unlockMessage.isEmpty {
                Text(model.unlockMessage).font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
        .glassCard()
        .alert("确认远程开锁？", isPresented: $showUnlockConfirm1) {
            Button("取消", role: .cancel) {}
            Button("继续", role: .destructive) { showUnlockConfirm2 = true }
        } message: {
            Text("将通过涂鸦云端给九邻 S18FV 下发免密开门指令。")
        }
        .alert("再次确认", isPresented: $showUnlockConfirm2) {
            Button("取消", role: .cancel) {}
            Button("确认开锁", role: .destructive) {
                Task { await model.remoteUnlock() }
            }
        } message: {
            Text("请确认门前是本人或可信的人，再点确认开锁。")
        }
    }

    private var logsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("开门记录（近 30 天）").font(.headline)
            if model.openLogs.isEmpty {
                Text("暂无记录，或还没刷新成功").font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(model.openLogs) { log in
                    HStack {
                        Image(systemName: "door.left.hand.open")
                            .foregroundStyle(.orange)
                        Text(log.title)
                        Spacer()
                        Text(log.timeText).foregroundStyle(.secondary).font(.subheadline)
                    }
                    Divider()
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var dpCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("设备状态 DP").font(.headline)
            ForEach(model.dps, id: \.code) { dp in
                HStack {
                    Text(dp.code).font(.footnote.monospaced())
                    Spacer()
                    Text(dp.value).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

// MARK: - 视频

struct VideoView: View {
    @EnvironmentObject var model: AppModel
    @State private var player: AVPlayer? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let url = model.hlsURL {
                        VideoPlayer(player: player)
                            .frame(height: 240)
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                            .onAppear {
                                if player == nil {
                                    player = AVPlayer(url: url)
                                    player?.play()
                                }
                            }
                            .onChange(of: model.hlsURL) { _, newURL in
                                if let newURL {
                                    player = AVPlayer(url: newURL)
                                    player?.play()
                                }
                            }
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "video.slash")
                                .font(.largeTitle).foregroundStyle(.secondary)
                            Text("还没取到画面").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 240)
                        .glassCard()
                    }

                    Button {
                        Task { await model.loadVideo() }
                    } label: {
                        Label(model.loadingVideo ? "取流中…" : "获取猫眼画面（HLS）",
                              systemImage: "play.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(!model.hasCredentials || model.loadingVideo)

                    if let supports = model.supportsWebRTC {
                        Label(supports ? "WebRTC 配置：设备支持（supports_webrtc=true）"
                                       : "WebRTC 配置：设备不支持（supports_webrtc=false）",
                              systemImage: supports ? "checkmark.circle" : "xmark.circle")
                            .font(.footnote)
                            .foregroundStyle(supports ? .green : .red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !model.videoMessage.isEmpty {
                        Text(model.videoMessage).font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Label("事件录像（云存储）", systemImage: "film.stack")
                            .font(.headline)
                        Text("入口预留：先在诊断页看第 11–14 项——云存储开关、录像时间线、门锁相册、封面图。官方云存储 HLS 回放强制要回调服务取解密密钥，纯手机 App 缺这一环；门锁事件封面/视频走开门与告警记录的 media_infos（加密，需实测解密）。诊断结果出来再决定回放怎么做。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(corner: 18)

                    Text("对讲与门铃来电推送：第一版待验证。涂鸦云 API 只给 WebRTC 配置，信令协商未公开；先验证 HLS 单向看画面和 supports_webrtc 结果，再决定对讲路线。")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .navigationTitle("视频猫眼")
        }
    }
}

// MARK: - 诊断

struct DiagView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Button {
                        Task { await model.runDiagnostics() }
                    } label: {
                        Label(model.diagRunning ? "诊断中…" : "一键诊断（14 项）",
                              systemImage: "stethoscope")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(model.diagRunning)

                    Text("逐项实测 token、设备详情、DP、开门/告警记录、开锁方式、WebRTC 配置与 HLS/RTSP 取流。返回 JSON 已打码，可直接截图。")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    ForEach(model.diagItems) { item in
                        DiagRow(item: item)
                    }
                }
                .padding()
            }
            .navigationTitle("诊断")
        }
    }
}

struct DiagRow: View {
    let item: DiagItem
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                switch item.state {
                case .ok:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .fail:
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                case .running:
                    ProgressView()
                case .pending:
                    Image(systemName: "circle").foregroundStyle(.secondary)
                }
                Text(item.name).font(.subheadline.bold())
                Spacer()
                if !item.json.isEmpty {
                    Button(expanded ? "收起" : "详情") { expanded.toggle() }
                        .font(.footnote)
                }
            }
            if !item.detail.isEmpty {
                Text(item.detail).font(.footnote)
                    .foregroundStyle(item.state == .fail ? .red : .secondary)
            }
            if expanded && !item.json.isEmpty {
                Text(item.json)
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 18)
    }
}

// MARK: - 设置

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var inputID = ""
    @State private var inputSecret = ""
    @State private var inputDevice = ""
    @State private var savedNote = ""
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            Form {
                Section("涂鸦云项目凭据（只存本机 Keychain）") {
                    TextField(model.accessID.isEmpty ? "Access ID" : "Access ID（已保存，留空不改）",
                              text: $inputID)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField(model.hasSecret ? "Access Secret（已保存，留空不改）" : "Access Secret",
                                text: $inputSecret)
                    TextField(model.deviceID.isEmpty ? "Device ID" : "Device ID（已保存，留空不改）",
                              text: $inputDevice)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("保存到本机") {
                        model.saveCredentials(accessID: inputID,
                                              secret: inputSecret,
                                              deviceID: inputDevice)
                        inputID = ""; inputSecret = ""; inputDevice = ""
                        savedNote = "已保存。去诊断页跑一键诊断验证。"
                    }
                    if !savedNote.isEmpty {
                        Text(savedNote).font(.footnote).foregroundStyle(.green)
                    }
                }
                Section("当前已保存（打码显示，可截图）") {
                    LabeledContent("Access ID", value: Mask.middle(model.accessID))
                    LabeledContent("Access Secret", value: model.hasSecret ? "已保存 ••••" : "（未填）")
                    LabeledContent("Device ID", value: Mask.middle(model.deviceID))
                    LabeledContent("数据中心", value: "中国 openapi.tuyacn.com")
                }
                Section {
                    Button("清除全部凭据", role: .destructive) {
                        showClearConfirm = true
                    }
                } footer: {
                    Text("凭据只存在这台 iPhone 的 Keychain 里，不进代码、不进仓库、不要发到聊天。Access ID/Secret 在涂鸦开发者平台「小智门锁」项目概况的授权密钥里，Device ID 在设备列表里。")
                }
            }
            .navigationTitle("设置")
            .alert("清除全部凭据？", isPresented: $showClearConfirm) {
                Button("取消", role: .cancel) {}
                Button("清除", role: .destructive) { model.clearCredentials() }
            }
        }
    }
}

// MARK: - 液态玻璃

extension View {
    @ViewBuilder
    func glassCard(corner: CGFloat = 24) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: corner))
        } else {
            self.background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: corner))
                .overlay(RoundedRectangle(cornerRadius: corner)
                    .stroke(.white.opacity(0.35), lineWidth: 1))
        }
    }
}
