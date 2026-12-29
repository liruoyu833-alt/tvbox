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
                            Image(systemName: "video.slash")
                                .font(.largeTitle).foregroundStyle(.secondary)
                            Text("还没取到画面").foregroundStyle(.secondary)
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
                    .stroke(Color.primary.opacity(0.15), lineWidth: 1))
        }
    }
}
