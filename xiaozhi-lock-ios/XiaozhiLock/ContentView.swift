import SwiftUI
import AVKit
import Combine
import CoreMedia

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("appearanceMode") private var appearanceMode = "system"

    private var colorScheme: ColorScheme? {
        switch appearanceMode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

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
        .preferredColorScheme(colorScheme)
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
            .background(WarmBackground())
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
        VStack(spacing: 12) {
            LockIllustration()
                .frame(height: 330)
                .frame(maxWidth: .infinity)
            Text(model.deviceName.isEmpty ? "九邻 S18FV" : model.deviceName)
                .font(.title2.bold())
            Text([model.productName, model.category]
                .filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                if let online = model.isOnline {
                    Label(online ? "在线" : "离线",
                          systemImage: online ? "wifi" : "wifi.slash")
                        .font(.subheadline.bold())
                        .foregroundStyle(online ? .green : .red)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                if let battery = model.batteryText {
                    Label("电量 \(battery)", systemImage: "battery.75percent")
                        .font(.subheadline)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                Label("Qeelink", systemImage: "lock.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            if !model.hasCredentials {
                Text("还没填凭据，去设置页填 Access ID / Secret / Device ID 后点右上角刷新。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.vertical, 18)
        .padding(.horizontal)
        .frame(maxWidth: .infinity)
        .glassCard(corner: 32)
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

/// 播放器盒子：AVPlayerLayer 自定义视图 + 播放诊断。
/// 第一版 bug：重取流时 hlsURL 先置 nil 使 VideoPlayer 被移除，旧 player 还在，
/// 新地址出现时 onAppear 因 player 非 nil 不重建、onChange 又不触发，播的还是旧过期地址。
/// 第二版每次取流用 generation 强制换 item，诊断行如实显示状态/轨道/错误。
@MainActor
final class PlayerBox: ObservableObject {
    let player = AVPlayer()
    @Published var diag: [String] = ["播放器：未开始"]
    private var cancellables: Set<AnyCancellable> = []
    private var timer: Timer? = nil
    private var loadedGeneration = -1

    func load(url: URL, generation: Int) {
        guard generation != loadedGeneration else { return }
        loadedGeneration = generation
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 2
        player.automaticallyWaitsToMinimizeStalling = false
        player.replaceCurrentItem(with: item)
        observe(item: item)
        player.play()
        diag = ["播放器：已换新地址（第 \(generation) 次取流），开始播放"]
        startTimer()
    }

    private func observe(item: AVPlayerItem) {
        cancellables.removeAll()
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshDiag() }
            .store(in: &cancellables)
        item.publisher(for: \.presentationSize)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshDiag() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
                self?.diag.append("播放中断错误：\(err.map { "code \($0.code) \($0.localizedDescription)" } ?? "未知")")
            }
            .store(in: &cancellables)
        Task { @MainActor in
            let tracks = (try? await item.asset.loadTracks(withMediaType: .video)) ?? []
            let audio = (try? await item.asset.loadTracks(withMediaType: .audio)) ?? []
            var lines = ["轨道：视频 \(tracks.count) 条，音频 \(audio.count) 条"]
            for t in tracks {
                if let size = try? await t.load(.naturalSize) {
                    lines.append("视频轨尺寸：\(Int(size.width))x\(Int(size.height))")
                }
                if let descs = try? await t.load(.formatDescriptions) {
                    for d in descs {
                        let codec = CMFormatDescriptionGetMediaSubType(d)
                        let fourCC = String(bytes: [UInt8((codec >> 24) & 0xff), UInt8((codec >> 16) & 0xff),
                                                    UInt8((codec >> 8) & 0xff), UInt8(codec & 0xff)],
                                            encoding: .ascii) ?? "?"
                        lines.append("视频编码 fourCC：\(fourCC)")
                    }
                }
            }
            diag.append(contentsOf: lines)
            refreshDiag()
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshDiag() }
        }
    }

    func refreshDiag() {
        guard let item = player.currentItem else { return }
        let statusText: String
        switch item.status {
        case .readyToPlay: statusText = "readyToPlay"
        case .failed: statusText = "failed"
        case .unknown: statusText = "unknown"
        @unknown default: statusText = "other"
        }
        var lines: [String] = []
        lines.append("播放状态：item=\(statusText)，timeControl=\(player.timeControlStatus.rawValue)，rate=\(player.rate)")
        let size = item.presentationSize
        lines.append("presentationSize：\(Int(size.width))x\(Int(size.height))\(size == .zero ? "（为 0 = 还没解出画面）" : "")")
        lines.append("缓冲：isPlaybackLikelyToKeepUp=\(item.isPlaybackLikelyToKeepUp)，bufferEmpty=\(item.isPlaybackBufferEmpty)")
        if let err = item.error as NSError? {
            lines.append("播放错误：code \(err.code) \(err.localizedDescription)")
        }
        if let event = item.accessLog()?.events.last {
            lines.append("码率：indicated \(Int(event.indicatedBitrate / 1000))kbps，observed \(Int(event.observedBitrate / 1000))kbps，已下载 \(event.numberOfBytesTransferred / 1024)KB")
        }
        if let errEvent = item.errorLog()?.events.last {
            lines.append("错误日志：status \(errEvent.errorStatusCode) \(errEvent.errorComment ?? "")")
        }
        // 保留轨道/编码等一次性行，只替换状态类行
        let keep = diag.filter { $0.hasPrefix("轨道") || $0.hasPrefix("视频轨") || $0.hasPrefix("视频编码") || $0.hasPrefix("播放中断") }
        diag = lines + keep
    }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        v.backgroundColor = .black
        return v
    }
    func updateUIView(_ uiView: PlayerUIView, context: Context) {
        if uiView.playerLayer.player !== player { uiView.playerLayer.player = player }
    }
    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

struct VideoView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var box = PlayerBox()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let url = model.hlsURL {
                        PlayerLayerView(player: box.player)
                            .frame(height: 440)
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                            .onAppear { box.load(url: url, generation: model.hlsGeneration) }
                            .onChange(of: model.hlsGeneration) { _, _ in
                                if let u = model.hlsURL { box.load(url: u, generation: model.hlsGeneration) }
                            }
                    } else {
                        VStack(spacing: 10) {
                            LockIllustration()
                                .frame(height: 260)
                            Text("还没取到画面，点下面按钮取流").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 440)
                        .glassCard()
                    }

                    Button {
                        Task { await model.loadVideo() }
                    } label: {
                        Label(model.loadingVideo ? "取流中…" : "获取猫眼画面（HLS，第二版带 uid 优先）",
                              systemImage: "play.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(!model.hasCredentials || model.loadingVideo)

                    if !model.videoMessage.isEmpty {
                        Text(model.videoMessage).font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Label("播放诊断（可截图，已打码）", systemImage: "waveform.path.ecg")
                            .font(.subheadline.bold())
                        ForEach(Array(model.videoDiag.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption.monospaced())
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(Array(box.diag.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption.monospaced())
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if model.videoDiag.isEmpty {
                            Text("点上面按钮取流后这里显示取流变体、m3u8 清单与播放状态。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(corner: 18)

                    if let supports = model.supportsWebRTC {
                        Label(supports ? "WebRTC 配置：设备支持（supports_webrtc=true）"
                                       : "WebRTC 配置：设备不支持（supports_webrtc=false）",
                              systemImage: supports ? "checkmark.circle" : "xmark.circle")
                            .font(.footnote)
                            .foregroundStyle(supports ? .green : .red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Label("事件录像（云存储）", systemImage: "film.stack")
                            .font(.headline)
                        Text("入口预留：云存储开关、录像时间线、门锁相册诊断均已成功；官方云存储 HLS 回放强制要回调服务取解密密钥，纯手机 App 缺这一环，后续再攻。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(corner: 18)

                    Text("对讲：WebRTC 已实测不支持（115029），双向对讲需另寻路线；先把猫眼画面看通。")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .background(WarmBackground())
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
            .background(WarmBackground())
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
    @AppStorage("appearanceMode") private var appearanceMode = "system"

    var body: some View {
        NavigationStack {
            Form {
                Section("外观") {
                    Picker("外观模式", selection: $appearanceMode) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    }
                    .pickerStyle(.segmented)
                }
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
                    LabeledContent("版本", value: "第二版 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))")
                }
                Section {
                    Button("清除全部凭据", role: .destructive) {
                        showClearConfirm = true
                    }
                } footer: {
                    Text("凭据只存在这台 iPhone 的 Keychain 里，不进代码、不进仓库、不要发到聊天。Access ID/Secret 在涂鸦开发者平台「小智门锁」项目概况的授权密钥里，Device ID 在设备列表里。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(WarmBackground())
            .navigationTitle("设置")
            .alert("清除全部凭据？", isPresented: $showClearConfirm) {
                Button("取消", role: .cancel) {}
                Button("清除", role: .destructive) { model.clearCredentials() }
            }
        }
    }
}

// MARK: - 暖色氛围背景（参考图一：暖棕琥珀光晕 / 浅色奶油暖白）

struct WarmBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            if scheme == .dark {
                LinearGradient(colors: [Color(red: 0.16, green: 0.08, blue: 0.03),
                                        Color(red: 0.35, green: 0.18, blue: 0.07),
                                        Color(red: 0.22, green: 0.11, blue: 0.04)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color.orange.opacity(0.55), .clear],
                               center: .topTrailing, startRadius: 10, endRadius: 420)
                RadialGradient(colors: [Color(red: 1.0, green: 0.62, blue: 0.25).opacity(0.35), .clear],
                               center: .bottomLeading, startRadius: 10, endRadius: 380)
                // 右侧暖光灯带
                HStack {
                    Spacer()
                    RoundedRectangle(cornerRadius: 6)
                        .fill(LinearGradient(colors: [.orange, Color(red: 1, green: 0.75, blue: 0.35)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 7)
                        .blur(radius: 7)
                        .opacity(0.75)
                        .padding(.trailing, 14)
                }
            } else {
                LinearGradient(colors: [Color(red: 1.0, green: 0.97, blue: 0.91),
                                        Color(red: 0.98, green: 0.89, blue: 0.76),
                                        Color(red: 0.96, green: 0.83, blue: 0.66)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color.orange.opacity(0.28), .clear],
                               center: .topTrailing, startRadius: 10, endRadius: 420)
                RadialGradient(colors: [Color(red: 1.0, green: 0.72, blue: 0.42).opacity(0.22), .clear],
                               center: .bottomLeading, startRadius: 10, endRadius: 380)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - 九邻 S18 智能锁矢量手绘（不扣图，纯 SwiftUI Shape/渐变）

struct LockIllustration: View {
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let w = h / 3.35
            let u = w / 120          // 设计坐标单位（面板宽 120）
            ZStack {
                // 地面暖光晕
                Ellipse()
                    .fill(RadialGradient(colors: [Color.orange.opacity(0.4), .clear],
                                         center: .center, startRadius: 2, endRadius: w * 0.95))
                    .frame(width: w * 1.9, height: h * 0.16)
                    .offset(y: h * 0.46)
                // 主面板
                RoundedRectangle(cornerRadius: 14 * u)
                    .fill(LinearGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.18),
                                                  Color(red: 0.02, green: 0.03, blue: 0.06),
                                                  Color(red: 0.07, green: 0.09, blue: 0.14)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: w, height: h)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14 * u)
                            .stroke(LinearGradient(colors: [.white.opacity(0.85), .gray.opacity(0.25),
                                                            .white.opacity(0.55), .black.opacity(0.6)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    lineWidth: max(1, 1.6 * u))
                    )
                    .shadow(color: .black.opacity(0.55), radius: 18 * u, x: 0, y: 10 * u)
                // 左侧金属高光
                RoundedRectangle(cornerRadius: 3 * u)
                    .fill(LinearGradient(colors: [.white.opacity(0.35), .clear],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 3.5 * u, height: h * 0.92)
                    .offset(x: -w / 2 + 7 * u)
                VStack(spacing: 0) {
                    lens(u: u)
                        .padding(.top, 16 * u)
                    // 蓝色小屏
                    RoundedRectangle(cornerRadius: 3 * u)
                        .fill(LinearGradient(colors: [Color(red: 0.25, green: 0.45, blue: 1.0),
                                                      Color(red: 0.10, green: 0.22, blue: 0.85)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 44 * u, height: 17 * u)
                        .overlay(
                            VStack(spacing: 2.5 * u) {
                                Capsule().fill(.white.opacity(0.9)).frame(width: 26 * u, height: 2.4 * u)
                                Capsule().fill(.white.opacity(0.55)).frame(width: 18 * u, height: 2 * u)
                            }
                        )
                        .shadow(color: .blue.opacity(0.7), radius: 6 * u)
                        .padding(.top, 20 * u)
                    keypad(u: u)
                        .padding(.top, 16 * u)
                    Image(systemName: "bell.fill")
                        .font(.system(size: 11 * u))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.top, 8 * u)
                    Spacer()
                }
                .frame(width: w, height: h)
                // 下部把手块（前凸）
                VStack(spacing: 0) {
                    Spacer()
                    ZStack {
                        RoundedRectangle(cornerRadius: 13 * u)
                            .fill(LinearGradient(colors: [Color(red: 0.13, green: 0.15, blue: 0.20),
                                                          Color(red: 0.03, green: 0.04, blue: 0.07)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(
                                RoundedRectangle(cornerRadius: 13 * u)
                                    .stroke(LinearGradient(colors: [.white.opacity(0.8), .gray.opacity(0.2),
                                                                    .white.opacity(0.45)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                                            lineWidth: max(1, 1.5 * u))
                            )
                            .shadow(color: .black.opacity(0.6), radius: 12 * u, x: 0, y: 6 * u)
                        VStack(spacing: 0) {
                            // 蓝色发光指纹方框
                            RoundedRectangle(cornerRadius: 6 * u)
                                .stroke(Color(red: 0.30, green: 0.62, blue: 1.0), lineWidth: max(1.2, 2.4 * u))
                                .frame(width: 27 * u, height: 27 * u)
                                .background(
                                    RoundedRectangle(cornerRadius: 6 * u)
                                        .fill(Color.blue.opacity(0.18))
                                )
                                .shadow(color: Color(red: 0.3, green: 0.6, blue: 1.0), radius: 9 * u)
                                .padding(.top, 20 * u)
                            Spacer()
                            Text("Qeelink")
                                .font(.system(size: 15 * u, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.bottom, 26 * u)
                        }
                    }
                    .frame(width: w * 0.94, height: h * 0.40)
                    .offset(x: 4 * u)
                }
                .frame(width: w, height: h)
            }
            .frame(width: geo.size.width, height: h)
        }
        .aspectRatio(120.0 / 402.0, contentMode: .fit)
    }

    private func lens(u: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.16, green: 0.22, blue: 0.38),
                                              Color(red: 0.04, green: 0.06, blue: 0.12)],
                                     center: .center, startRadius: 2, endRadius: 46 * u))
                .frame(width: 88 * u, height: 88 * u)
                .overlay(Circle().stroke(
                    LinearGradient(colors: [.white.opacity(0.75), .blue.opacity(0.35), .white.opacity(0.5)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: max(1, 1.8 * u)))
            // 放射刻度
            ForEach(0..<28, id: \.self) { i in
                Capsule()
                    .fill(.white.opacity(i % 7 == 0 ? 0.85 : 0.4))
                    .frame(width: 1.6 * u, height: (i % 7 == 0 ? 9 : 5.5) * u)
                    .offset(y: -36 * u)
                    .rotationEffect(.degrees(Double(i) / 28 * 360))
            }
            // 镜头放射光线
            ForEach(0..<6, id: \.self) { i in
                Capsule()
                    .fill(LinearGradient(colors: [.white.opacity(0.0), .white.opacity(0.75), .white.opacity(0.0)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 1.8 * u, height: 52 * u)
                    .rotationEffect(.degrees(Double(i) * 30 + 12))
            }
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.45, green: 0.65, blue: 1.0),
                                              Color(red: 0.05, green: 0.10, blue: 0.30)],
                                     center: .center, startRadius: 1, endRadius: 15 * u))
                .frame(width: 30 * u, height: 30 * u)
                .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
            Circle().fill(.white)
                .frame(width: 5 * u, height: 5 * u)
                .offset(x: -6 * u, y: -7 * u)
                .blur(radius: 0.6 * u)
            Text("3D FACE")
                .font(.system(size: 7.5 * u, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .offset(y: -49 * u)
        }
        .frame(width: 96 * u, height: 96 * u)
    }

    private func keypad(u: CGFloat) -> some View {
        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(30 * u), spacing: 6 * u), count: 3),
                         spacing: 9 * u) {
            ForEach(keys, id: \.self) { k in
                Text(k)
                    .font(.system(size: 15 * u, weight: .light, design: .rounded))
                    .foregroundStyle(.white.opacity(0.88))
                    .shadow(color: .white.opacity(0.65), radius: 3 * u)
                    .frame(width: 30 * u, height: 19 * u)
            }
        }
    }
}

// MARK: - 液态玻璃（暖色版）

struct GlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var corner: CGFloat
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .background(
                    (scheme == .dark ? Color(red: 0.30, green: 0.16, blue: 0.07)
                                     : Color.white).opacity(scheme == .dark ? 0.28 : 0.42),
                    in: RoundedRectangle(cornerRadius: corner)
                )
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: corner))
                .overlay(
                    RoundedRectangle(cornerRadius: corner)
                        .stroke(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.45 : 0.8),
                                                        .white.opacity(0.08)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                lineWidth: 1)
                )
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: corner))
                .overlay(
                    RoundedRectangle(cornerRadius: corner)
                        .stroke(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.4 : 0.85),
                                                        Color.primary.opacity(0.08)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                lineWidth: 1)
                )
        }
    }
}

extension View {
    func glassCard(corner: CGFloat = 24) -> some View {
        modifier(GlassCardModifier(corner: corner))
    }
}
