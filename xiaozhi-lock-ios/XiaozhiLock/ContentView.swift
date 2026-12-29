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
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                if let battery = model.batteryText {
                    Label("电量 \(battery)", systemImage: "battery.75percent")
                        .font(.subheadline)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                Label("Qeelink", systemImage: "lock.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Color.white.opacity(0.14), in: Capsule())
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
            Text("开关门记录（近 30 天）").font(.headline)
            if model.openLogs.isEmpty {
                Text("暂无记录，或还没刷新成功").font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(model.openLogs) { log in
                    HStack(spacing: 10) {
                        Label(log.kindText, systemImage: kindIcon(log.kind))
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(kindColor(log.kind), in: Capsule())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(log.title)
                            let method = AppModel.unlockCodeName(log.code)
                            if method != log.title {
                                Text(method).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(log.timeText).foregroundStyle(.secondary).font(.subheadline)
                    }
                    Divider()
                }
                Text("开门来自开门记录接口，锁门/关门来自设备上报日志；锁若未上报关锁事件，这里只显示开门。")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func kindIcon(_ kind: OpenLogEntry.Kind) -> String {
        switch kind {
        case .unlock, .doorOpened: return "lock.open.fill"
        case .lock: return "lock.fill"
        case .doorClosed: return "door.right.hand.closed"
        }
    }

    private func kindColor(_ kind: OpenLogEntry.Kind) -> Color {
        switch kind {
        case .unlock, .doorOpened: return .orange
        case .lock: return .green
        case .doorClosed: return .teal
        }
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
    @Published var isMuted = true
    var onStall: (() -> Void)?
    private var cancellables: Set<AnyCancellable> = []
    private var timer: Timer? = nil
    private var loadedGeneration = -1
    private var server: LocalHLSServer? = nil
    private var proxyDiag: [String] = []
    private var loadStartedAt = Date()
    private var lastTime: Double = 0
    private var stallNotified = false
    private var seekedToLive = false

    func load(url: URL, generation: Int) {
        guard generation != loadedGeneration else { return }
        loadedGeneration = generation
        loadStartedAt = Date()
        lastTime = 0
        stallNotified = false
        seekedToLive = false
        proxyDiag = []
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        // 第四版：本地 HTTP 服务轮询上游清单、解密分片、托管明文 HLS 给 AVPlayer
        server?.stop()
        let server = LocalHLSServer(upstream: url)
        server.onDiag = { [weak self] line in
            Task { @MainActor in
                guard let self else { return }
                let prefix = String(line.prefix(4))
                self.proxyDiag.removeAll { $0.hasPrefix(prefix) }
                self.proxyDiag.append(line)
                self.refreshDiag()
            }
        }
        self.server = server
        diag = ["播放器：本地服务启动中，拉首批分片…"]
        Task { @MainActor in
            do {
                let localURL = try await server.start()
                guard generation == self.loadedGeneration else { return }
                let item = AVPlayerItem(url: localURL)
                item.preferredForwardBufferDuration = 2
                self.player.automaticallyWaitsToMinimizeStalling = false
                self.player.isMuted = self.isMuted
                self.player.replaceCurrentItem(with: item)
                self.observe(item: item)
                self.player.playImmediately(atRate: 1)
            } catch {
                self.diag.append("本地服务启动失败：\(error.localizedDescription)")
            }
        }
        diag = ["播放器：已换新地址（第 \(generation) 次取流），本地解密播放，先静音"]
        startTimer()
    }

    func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted
    }

    private func observe(item: AVPlayerItem) {
        cancellables.removeAll()
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if item.status == .readyToPlay {
                    self.seekToLiveEdgeIfNeeded(item: item)
                    self.player.playImmediately(atRate: 1)
                }
                self.refreshDiag()
            }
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
            var lines = ["轨道：视频 \(tracks.count) 条，音频 \(audio.count) 条（HLS 轨道为空可能正常）"]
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

    private func seekToLiveEdgeIfNeeded(item: AVPlayerItem) {
        guard !seekedToLive, let range = item.seekableTimeRanges.last?.timeRangeValue else { return }
        let start = CMTimeGetSeconds(range.start)
        let end = start + CMTimeGetSeconds(range.duration)
        let now = CMTimeGetSeconds(item.currentTime())
        if end.isFinite, end - now > 8 {
            seekedToLive = true
            item.seek(to: CMTime(seconds: end - 2, preferredTimescale: 600),
                      toleranceBefore: .zero, toleranceAfter: .zero)
            diag.append("已跳到直播边缘（seekable 末尾前 2 秒）")
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let item = player.currentItem else { return }
        if item.status == .readyToPlay, player.rate == 0 {
            player.playImmediately(atRate: 1)
        }
        let t = CMTimeGetSeconds(item.currentTime())
        let advancing = t.isFinite && t > lastTime + 0.1
        if advancing { lastTime = t }
        // 8 秒 rate 仍为 0 且时间不前进：通知上层自动重取流一次
        if !stallNotified, Date().timeIntervalSince(loadStartedAt) > 12,
           player.rate == 0, !advancing {
            stallNotified = true
            diag.append("卡住检测：12 秒 rate=0 且 currentTime 不前进，自动重取流一次")
            onStall?()
        }
        refreshDiag()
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
        let reason: String
        switch player.reasonForWaitingToPlay {
        case .toMinimizeStalls: reason = "toMinimizeStalls"
        case .evaluatingBufferingRate: reason = "evaluatingBufferingRate"
        case .noItemToPlay: reason = "noItemToPlay"
        case .interstitialEvent: reason = "interstitialEvent"
        case .waitingForCoordinatedPlayback: reason = "waitingForCoordinatedPlayback"
        default: reason = "无"
        }
        let t = CMTimeGetSeconds(item.currentTime())
        var lines: [String] = []
        lines.append("播放状态：item=\(statusText)，timeControl=\(player.timeControlStatus.rawValue)，rate=\(player.rate)，等待原因=\(reason)")
        lines.append("currentTime：\(t.isFinite ? String(format: "%.1f", t) : "未知") 秒\(t > 0.5 ? "（在前进）" : "（还没动）")，静音=\(isMuted)")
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
        let keep = diag.filter { $0.hasPrefix("轨道") || $0.hasPrefix("视频轨") || $0.hasPrefix("视频编码") || $0.hasPrefix("播放中断") || $0.hasPrefix("卡住检测") || $0.hasPrefix("已跳到") }
        diag = lines + proxyDiag + keep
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
                            .onAppear {
                                box.onStall = { model.retryVideoOnce() }
                                box.load(url: url, generation: model.hlsGeneration)
                            }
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
                        Label(model.loadingVideo ? "取流中…" : "获取猫眼画面（HLS，第四版本地解密）",
                              systemImage: "play.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(!model.hasCredentials || model.loadingVideo)

                    if model.hlsURL != nil {
                        Button {
                            box.toggleMute()
                        } label: {
                            Label(box.isMuted ? "打开声音" : "静音",
                                  systemImage: box.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.subheadline)
                                .padding(.horizontal, 16).padding(.vertical, 8)
                                .background(Color.white.opacity(0.14), in: Capsule())
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }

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
    @AppStorage("bgPreset") private var bgPreset = "amber"
    @AppStorage("bgCustomHex") private var bgCustomHex = "FF8C2E"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    sectionCard(title: "外观", icon: "circle.lefthalf.filled") {
                        Picker("外观模式", selection: $appearanceMode) {
                            Text("跟随系统").tag("system")
                            Text("浅色").tag("light")
                            Text("深色").tag("dark")
                        }
                        .pickerStyle(.segmented)
                    }

                    sectionCard(title: "背景", icon: "paintpalette.fill") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3),
                                  spacing: 12) {
                            ForEach(BGPreset.all) { preset in
                                Button {
                                    bgPreset = preset.id
                                } label: {
                                    VStack(spacing: 6) {
                                        Circle()
                                            .fill(LinearGradient(colors: preset.glows,
                                                                 startPoint: .topLeading,
                                                                 endPoint: .bottomTrailing))
                                            .frame(width: 44, height: 44)
                                            .overlay(Circle().stroke(
                                                bgPreset == preset.id ? Color.orange : .white.opacity(0.4),
                                                lineWidth: bgPreset == preset.id ? 3 : 1))
                                        Text(preset.name).font(.caption)
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        divider
                        HStack {
                            ColorPicker("自定义颜色", selection: Binding(
                                get: { Color(hex: bgCustomHex) },
                                set: { bgCustomHex = $0.hexString; bgPreset = "custom" }
                            ), supportsOpacity: false)
                            if bgPreset == "custom" {
                                Label("使用中", systemImage: "checkmark.circle.fill")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }

                    sectionCard(title: "涂鸦云项目凭据（只存本机 Keychain）", icon: "key.fill") {
                        fieldRow(icon: "person.text.rectangle") {
                            TextField(model.accessID.isEmpty ? "Access ID" : "Access ID（已保存，留空不改）",
                                      text: $inputID)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                        }
                        divider
                        fieldRow(icon: "lock.fill") {
                            SecureField(model.hasSecret ? "Access Secret（已保存，留空不改）" : "Access Secret",
                                        text: $inputSecret)
                        }
                        divider
                        fieldRow(icon: "iphone") {
                            TextField(model.deviceID.isEmpty ? "Device ID" : "Device ID（已保存，留空不改）",
                                      text: $inputDevice)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                        }
                        divider
                        Button {
                            model.saveCredentials(accessID: inputID,
                                                  secret: inputSecret,
                                                  deviceID: inputDevice)
                            inputID = ""; inputSecret = ""; inputDevice = ""
                            savedNote = "已保存。去诊断页跑一键诊断验证。"
                        } label: {
                            Label("保存到本机", systemImage: "square.and.arrow.down.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        if !savedNote.isEmpty {
                            Text(savedNote).font(.footnote).foregroundStyle(.green)
                        }
                    }

                    sectionCard(title: "当前已保存（打码显示，可截图）", icon: "eye.slash.fill") {
                        infoRow("Access ID", Mask.middle(model.accessID))
                        divider
                        infoRow("Access Secret", model.hasSecret ? "已保存 ••••" : "（未填）")
                        divider
                        infoRow("Device ID", Mask.middle(model.deviceID))
                        divider
                        infoRow("数据中心", "中国 openapi.tuyacn.com")
                        divider
                        infoRow("版本", "第四版 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))")
                    }

                    sectionCard(title: "危险区", icon: "exclamationmark.triangle.fill") {
                        Button(role: .destructive) {
                            showClearConfirm = true
                        } label: {
                            Label("清除全部凭据", systemImage: "trash.fill")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        Text("凭据只存在这台 iPhone 的 Keychain 里，不进代码、不进仓库、不要发到聊天。Access ID/Secret 在涂鸦开发者平台「小智门锁」项目概况的授权密钥里，Device ID 在设备列表里。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .background(WarmBackground())
            .navigationTitle("设置")
            .alert("清除全部凭据？", isPresented: $showClearConfirm) {
                Button("取消", role: .cancel) {}
                Button("清除", role: .destructive) { model.clearCredentials() }
            }
        }
    }

    private var divider: some View {
        Divider().overlay(Color.primary.opacity(0.08))
    }

    private func sectionCard<Content: View>(title: String, icon: String,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
            content()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 26)
    }

    private func fieldRow<Content: View>(icon: String,
                                         @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.orange)
                .frame(width: 22)
            content()
        }
        .padding(.vertical, 4)
    }

    private func infoRow(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 通透玻璃背景（第四版：彩色光晕打底，清玻璃透色，深浅都不灰）

/// 背景预设：三团光晕色，深浅模式共用（底色随深浅变）。
struct BGPreset: Identifiable {
    let id: String
    let name: String
    let glows: [Color]
    static let all: [BGPreset] = [
        BGPreset(id: "amber", name: "暖琥珀", glows: [
            Color(red: 1.0, green: 0.55, blue: 0.18),
            Color(red: 1.0, green: 0.72, blue: 0.30),
            Color(red: 0.92, green: 0.35, blue: 0.45)]),
        BGPreset(id: "ocean", name: "深海蓝", glows: [
            Color(red: 0.10, green: 0.45, blue: 0.95),
            Color(red: 0.15, green: 0.75, blue: 0.90),
            Color(red: 0.35, green: 0.40, blue: 0.95)]),
        BGPreset(id: "forest", name: "墨绿", glows: [
            Color(red: 0.10, green: 0.70, blue: 0.45),
            Color(red: 0.45, green: 0.85, blue: 0.40),
            Color(red: 0.10, green: 0.55, blue: 0.60)]),
        BGPreset(id: "violet", name: "紫夜", glows: [
            Color(red: 0.55, green: 0.30, blue: 0.95),
            Color(red: 0.85, green: 0.35, blue: 0.80),
            Color(red: 0.30, green: 0.35, blue: 0.95)]),
        BGPreset(id: "cream", name: "奶油粉", glows: [
            Color(red: 1.0, green: 0.70, blue: 0.60),
            Color(red: 1.0, green: 0.82, blue: 0.55),
            Color(red: 0.98, green: 0.60, blue: 0.70)]),
        BGPreset(id: "graphite", name: "石墨灰", glows: [
            Color(red: 0.55, green: 0.60, blue: 0.70),
            Color(red: 0.75, green: 0.78, blue: 0.85),
            Color(red: 0.40, green: 0.45, blue: 0.55)]),
    ]
    static func by(id: String) -> BGPreset { all.first { $0.id == id } ?? all[0] }
}

extension Color {
    init(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h = String(h.dropFirst()) }
        var v: UInt64 = 0
        Scanner(string: h).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 0xff) / 255,
                  green: Double((v >> 8) & 0xff) / 255,
                  blue: Double(v & 0xff) / 255)
    }
    var hexString: String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

struct WarmBackground: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage("bgPreset") private var bgPreset = "amber"
    @AppStorage("bgCustomHex") private var bgCustomHex = "FF8C2E"

    private var glows: [Color] {
        if bgPreset == "custom" {
            let c = Color(hex: bgCustomHex)
            return [c, c.opacity(0.85), c]
        }
        return BGPreset.by(id: bgPreset).glows
    }

    var body: some View {
        ZStack {
            if scheme == .dark {
                LinearGradient(colors: [Color(red: 0.16, green: 0.13, blue: 0.14),
                                        Color(red: 0.11, green: 0.10, blue: 0.13),
                                        Color(red: 0.08, green: 0.08, blue: 0.11)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                LinearGradient(colors: [Color(red: 1.0, green: 0.98, blue: 0.95),
                                        Color(red: 0.99, green: 0.95, blue: 0.90),
                                        Color(red: 0.97, green: 0.92, blue: 0.86)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            RadialGradient(colors: [glows[0].opacity(scheme == .dark ? 0.75 : 0.55), .clear],
                           center: .topTrailing, startRadius: 10, endRadius: 460)
            RadialGradient(colors: [glows[1].opacity(scheme == .dark ? 0.55 : 0.50), .clear],
                           center: .init(x: 0.12, y: 0.55), startRadius: 10, endRadius: 420)
            RadialGradient(colors: [glows[2].opacity(scheme == .dark ? 0.45 : 0.38), .clear],
                           center: .bottomTrailing, startRadius: 10, endRadius: 440)
        }
        .ignoresSafeArea()
    }
}

// MARK: - 九邻 S18 智能锁矢量手绘（不扣图，纯 SwiftUI Shape/渐变）

struct LockIllustration: View {
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let w = h / 3.05   // 第三版校准：锁身加宽，不再细长（面板 120×366）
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
                // 顶部短边缘反光（居中对称，不再有左侧长竖线）
                Capsule()
                    .fill(LinearGradient(colors: [.clear, .white.opacity(0.35), .clear],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: w * 0.55, height: 2 * u)
                    .offset(y: -h / 2 + 5 * u)
                VStack(spacing: 0) {
                    lens(u: u)
                        .padding(.top, 8 * u)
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
                        .padding(.top, 10 * u)
                    keypad(u: u)
                        .padding(.top, 10 * u)
                    Spacer()
                }
                .frame(width: w, height: h)
                // 下部把手块（前凸，与面板同中心轴对称）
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
                                .padding(.top, 18 * u)
                            Spacer()
                            Text("Qeelink")
                                .font(.system(size: 15 * u, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.bottom, 16 * u)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .frame(width: w - 12 * u, height: 122 * u)   // 与面板同中心轴，左右各内收 6u 严格对称；高度按实物收短
                    .padding(.bottom, 12 * u)
                }
                .frame(width: w, height: h)
            }
            .frame(width: geo.size.width, height: h)
        }
        .aspectRatio(120.0 / 366.0, contentMode: .fit)
    }

    private func lens(u: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.16, green: 0.22, blue: 0.38),
                                              Color(red: 0.04, green: 0.06, blue: 0.12)],
                                     center: .center, startRadius: 2, endRadius: 46 * u))
                .frame(width: 80 * u, height: 80 * u)
                .overlay(Circle().stroke(
                    LinearGradient(colors: [.white.opacity(0.75), .blue.opacity(0.35), .white.opacity(0.5)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: max(1, 1.8 * u)))
            // 放射刻度
            ForEach(0..<28, id: \.self) { i in
                Capsule()
                    .fill(.white.opacity(i % 7 == 0 ? 0.85 : 0.4))
                    .frame(width: 1.6 * u, height: (i % 7 == 0 ? 9 : 5.5) * u)
                    .offset(y: -32 * u)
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
                .offset(y: -45 * u)
        }
        .frame(width: 88 * u, height: 88 * u)
    }

    private func keypad(u: CGFloat) -> some View {
        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(30 * u), spacing: 6 * u), count: 3),
                         spacing: 6 * u) {
            ForEach(keys, id: \.self) { k in
                Text(k)
                    .font(.system(size: 15 * u, weight: .light, design: .rounded))
                    .foregroundStyle(.white.opacity(0.88))
                    .shadow(color: .white.opacity(0.65), radius: 3 * u)
                    .frame(width: 30 * u, height: 16 * u)
            }
        }
    }
}

// MARK: - 通透玻璃（第四版）

struct GlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var corner: CGFloat
    func body(content: Content) -> some View {
        content
            .modifier(ClearGlassModifier(corner: corner, scheme: scheme))
            .overlay(
                RoundedRectangle(cornerRadius: corner)
                    .stroke(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.75 : 0.95),
                                                    .white.opacity(0.12)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 0.8)
            )
            .shadow(color: Color(red: 0.40, green: 0.20, blue: 0.08).opacity(scheme == .dark ? 0.30 : 0.16),
                    radius: 18, x: 0, y: 8)
    }
}

/// 真通透玻璃：iOS 26 用 glassEffect(.clear)，不叠灰色 material/底衬；
/// 低版本只给极淡白 tint，让背景光晕透出来。
struct ClearGlassModifier: ViewModifier {
    var corner: CGFloat
    var scheme: ColorScheme
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.clear, in: RoundedRectangle(cornerRadius: corner))
        } else {
            content.background(Color.white.opacity(scheme == .dark ? 0.08 : 0.30),
                               in: RoundedRectangle(cornerRadius: corner))
        }
    }
}

extension View {
    func glassCard(corner: CGFloat = 24) -> some View {
        modifier(GlassCardModifier(corner: corner))
    }
}
