import SwiftUI
import AVKit
import Combine
import CoreMedia
import Photos
import VideoToolbox

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("appearanceMode") private var appearanceMode = "system"
    // 第十八版启动遮罩：第十七版加启动屏底色后打开仍闪一下。首帧闪烁推测来自
    // 玻璃材质/径向光晕/底栏首帧渲染与启动屏纯色之间的跳变。根层盖一层与主题
    // 背景完全相同的 WarmBackground，首帧稳定后淡出，把跳变盖住。
    @State private var launchCoverOpacity = 1.0
    @State private var launchDone = false

    private var colorScheme: ColorScheme? {
        switch appearanceMode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some View {
        // 第十六版：TabView 自带不透明底，根层背景会被挡住（第十五版整页纯黑）。
        // 改每页用 .themedBackground() 自带主题背景，全屏几何一致，push 不闪。
        ZStack {
            TabView {
                HomeView()
                    .tabItem { Label("门锁", systemImage: "lock.fill") }
                VideoView()
                    .tabItem { Label("视频", systemImage: "video.fill") }
                RecordsView()
                    .tabItem { Label("记录", systemImage: "list.bullet.rectangle.fill") }
                FeaturesView()
                    .tabItem { Label("功能", systemImage: "square.grid.2x2.fill") }
                SettingsView()
                    .tabItem { Label("设置", systemImage: "gearshape.fill") }
            }
            .tint(.orange)
            // 启动遮罩：与各页 themedBackground 同一张 WarmBackground，几何一致，
            // 淡出时背景无跳变，只露出已渲染稳定的内容。
            if launchCoverOpacity > 0 {
                WarmBackground()
                    .opacity(launchCoverOpacity)
                    .allowsHitTesting(false)
            }
        }
        .preferredColorScheme(colorScheme)
        // 启动期关隐式动画（遮罩淡出后恢复，不影响导航等后续动画）
        .transaction { if !launchDone { $0.animation = nil } }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                launchDone = true
                withAnimation(.easeOut(duration: 0.25)) { launchCoverOpacity = 0 }
            }
        }
    }
}

// MARK: - 首页

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var showUnlockConfirm1 = false
    @State private var showUnlockConfirm2 = false
    @State private var showDP = false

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
            .themedBackground()
            .navigationTitle("小智门锁")
            .toolbarBackground(.hidden, for: .navigationBar)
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
        VStack(spacing: 16) {
            // 第二十一版：删锁下「智能门锁」大字与 videolock 小字，
            // 顶部已有小智门锁标题；锁图放大居中
            LockIllustration()
                .frame(height: 370)
                .frame(maxWidth: .infinity)
            // 状态胶囊两行两列等高网格（第七版修四胶囊挤一行折字撑椭圆）
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)],
                      spacing: 10) {
                if let online = model.isOnline {
                    statusCapsule(online ? "在线" : "离线",
                                  icon: online ? "wifi" : "wifi.slash",
                                  color: online ? .green : .red)
                }
                if let door = model.doorStateText {
                    statusCapsule(door,
                                  icon: door == "门已关"
                                      ? "door.right.hand.closed"
                                      : "door.right.hand.open",
                                  color: door == "门已关" ? .teal : .orange)
                }
                if let battery = model.batteryText {
                    statusCapsule("电量 \(battery)", icon: "battery.75percent",
                                  color: .primary)
                }
                statusCapsule("Qeelink", icon: "lock.fill", color: .orange)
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

    private func statusCapsule(_ text: String, icon: String,
                               color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline.bold())
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(Color.white.opacity(0.10), in: Capsule())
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
            }
        }
        .padding()
        // 第十七版：记录回来前预留最小高度，防卡片从一小条撑开跳动
        .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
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
            Button {
                withAnimation { showDP.toggle() }
            } label: {
                HStack {
                    Text("设备状态 DP").font(.headline)
                    Spacer()
                    Image(systemName: showDP ? "chevron.up" : "chevron.down")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showDP {
                ForEach(model.dps, id: \.code) { dp in
                    HStack {
                        Text(dp.code).font(.footnote.monospaced())
                        Spacer()
                        Text(dp.value).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

// MARK: - 视频

/// 显示盒子（第七版）：分片拉取解密 → TS 解复用 → VideoToolbox 硬解 → 显示层。
/// 第六版诊断全绿（产帧 424/送帧 422/rendering）但黑屏：压缩帧直喂显示层且
/// 队列按 PTS 排序，B 帧参考顺序被打乱、也无法验证帧本身是否有像素。
/// 第七版按 DTS(到达)顺序送 VTDecompressionSession 硬解，解出像素帧再上屏，
/// 并对首帧做平均亮度探针，区分「帧本身黑」与「显示层没上屏」。
@MainActor
final class DisplayBox: ObservableObject {
    let displayLayer = AVSampleBufferDisplayLayer()
    @Published var diag: [String] = ["显示层：未开始"]
    @Published var isMuted = true
    var onStall: (() -> Void)?
    var onBlackFrame: ((String) -> Void)?
    var onBrightFrame: ((Double) -> Void)?
    private var blackNotified = false
    private var brightNotified = false
    private var rtspClient: RTSPClient? = nil
    private var demuxer: TSDemuxer? = nil
    private var fetchDiag: [String] = []
    private var timer: Timer? = nil
    private var loadedGeneration = -1
    private var loadStartedAt = Date()
    private var firstFrameAt: Date? = nil
    private var stallNotified = false
    private var frameQueue: [(due: Date, sample: CMSampleBuffer,
                              format: CMVideoFormatDescription, key: Bool)] = []
    private var anchorWall: Date? = nil
    private var anchorDTS: Double = 0
    private var enqueuedFrames = 0
    private var decodedFrames = 0
    private var decodeErrors = 0
    private var lastDecodeStatus: OSStatus = noErr
    private var brightnessText = "亮度探针：还没解出像素帧"
    private(set) var lastPixelBuffer: CVPixelBuffer? = nil
    private var droppedFrames = 0
    private var decodeSession: VTDecompressionSession? = nil
    private var decodeFormat: CMVideoFormatDescription? = nil
    private var callbackBox: DecodeCallbackBox? = nil
    private var timebase: CMTimebase? = nil

    init() {
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
        var tb: CMTimebase? = nil
        if CMTimebaseCreateWithMasterClock(allocator: kCFAllocatorDefault,
                                           masterClock: CMClockGetHostTimeClock(),
                                           timebaseOut: &tb) == noErr, let tb {
            CMTimebaseSetRate(tb, rate: 1.0)
            displayLayer.controlTimebase = tb
            timebase = tb
        }
    }

    func load(url: URL, generation: Int) {
        guard generation != loadedGeneration else { return }
        loadedGeneration = generation
        loadStartedAt = Date()
        firstFrameAt = nil
        stallNotified = false
        frameQueue = []
        anchorWall = nil
        enqueuedFrames = 0
        decodedFrames = 0
        decodeErrors = 0
        droppedFrames = 0
        blackNotified = false
        brightNotified = false
        brightnessText = "亮度探针：还没解出像素帧"
        lastPixelBuffer = nil
        fetchDiag = []
        teardownDecoder()
        displayLayer.flushAndRemoveImage()

        let demuxer = TSDemuxer()
        demuxer.onFrame = { [weak self] sample, _, dts, key, format in
            Task { @MainActor in
                self?.queueFrame(sample, dts: dts, key: key, format: format)
            }
        }
        self.demuxer = demuxer

        rtspClient?.stop()
        rtspClient = nil
        let client = RTSPClient(url: url)
        client.onDiag = { [weak self] line in
            Task { @MainActor in
                guard let self else { return }
                self.fetchDiag.append(line)
                let rtspLines = self.fetchDiag.filter { $0.hasPrefix("RTSP") }
                if rtspLines.count > 8 {
                    self.fetchDiag.removeAll { $0.hasPrefix("RTSP") }
                    self.fetchDiag += rtspLines.suffix(8)
                }
                self.refreshDiag()
            }
        }
        client.onAnnexB = { [weak demuxer] data, pts in
            demuxer?.feedAnnexB(data, pts: pts)
        }
        rtspClient = client
        client.start()
        diag = ["显示层：RTSP 直连（第 \(generation) 次取流），VT 硬解，先静音"]
        startTimer()
    }

    func toggleMute() { isMuted.toggle() }

    /// 当前帧截图存相册（第七版用硬解出的像素帧，第六版对压缩帧取图恒失败）。
    func snapshotToPhotos(completion: @escaping (String) -> Void) {
        guard let pixel = lastPixelBuffer else {
            completion("还没解出画面，截不了图"); return
        }
        let ci = CIImage(cvPixelBuffer: pixel)
        let context = CIContext()
        guard let cg = context.createCGImage(ci, from: ci.extent) else {
            completion("截图生成失败"); return
        }
        // 第十一版：与显示一致顺时针 90° 旋转后存相册（原帧横躺）
        let image = UIImage(cgImage: cg).rotatedClockwise(degrees: 90)
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion("相册权限没开，去系统设置里允许") }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) { ok, error in
                DispatchQueue.main.async {
                    completion(ok ? "已保存到相册"
                               : "保存失败：\(error?.localizedDescription ?? "未知")")
                }
            }
        }
    }

    private func queueFrame(_ sample: CMSampleBuffer, dts: Double, key: Bool,
                            format: CMVideoFormatDescription) {
        if anchorWall == nil {
            guard key else { droppedFrames += 1; return }
            anchorWall = Date().addingTimeInterval(0.3)
            anchorDTS = dts
        }
        let due = anchorWall!.addingTimeInterval(dts - anchorDTS)
        // 积压超约 6 秒：丢到最近关键帧并重建解码器，避免参考帧错乱
        if frameQueue.count > 150 {
            if let idx = frameQueue.lastIndex(where: { $0.key }) {
                droppedFrames += idx
                frameQueue.removeFirst(idx)
                anchorWall = Date().addingTimeInterval(0.2)
                anchorDTS = dts
                teardownDecoder()
            }
        }
        // 不排序：保持 DTS 到达顺序喂解码器（第六版按 PTS 排序是黑屏嫌疑）
        frameQueue.append((due: due, sample: sample, format: format, key: key))
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private var tickCount = 0
    private func tick() {
        tickCount += 1
        if displayLayer.status == .failed {
            displayLayer.flush()
        }
        let now = Date()
        while let first = frameQueue.first, first.due <= now {
            frameQueue.removeFirst()
            decode(first.sample, format: first.format)
        }
        if !stallNotified, Date().timeIntervalSince(loadStartedAt) > 15,
           decodedFrames == 0 {
            stallNotified = true
            onStall?()
        }
        if tickCount % 33 == 0 { refreshDiag() }
    }

    // MARK: - VideoToolbox 硬解

    private func teardownDecoder() {
        if let session = decodeSession {
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            VTDecompressionSessionInvalidate(session)
        }
        decodeSession = nil
        decodeFormat = nil
        callbackBox = nil
    }

    private func ensureDecoder(format: CMVideoFormatDescription) -> Bool {
        if decodeSession != nil, let existing = decodeFormat,
           CMFormatDescriptionEqual(existing, otherFormatDescription: format) {
            return true
        }
        teardownDecoder()
        let box = DecodeCallbackBox(owner: self)
        callbackBox = box
        var record = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: { refCon, _, status, _, imageBuffer, _, _ in
                guard let refCon else { return }
                let box = Unmanaged<DecodeCallbackBox>.fromOpaque(refCon)
                    .takeUnretainedValue()
                box.deliver(status: status, imageBuffer: imageBuffer)
            },
            decompressionOutputRefCon: Unmanaged.passUnretained(box).toOpaque())
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var session: VTDecompressionSession? = nil
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault, formatDescription: format,
            decoderSpecification: nil,
            imageBufferAttributes: attrs as CFDictionary,
            outputCallback: &record, decompressionSessionOut: &session)
        guard status == noErr, let session else {
            lastDecodeStatus = status
            decodeErrors += 1
            return false
        }
        VTSessionSetProperty(session,
                             key: kVTDecompressionPropertyKey_RealTime,
                             value: kCFBooleanTrue)
        decodeSession = session
        decodeFormat = format
        return true
    }

    private func decode(_ sample: CMSampleBuffer,
                        format: CMVideoFormatDescription) {
        guard ensureDecoder(format: format), let session = decodeSession else {
            // 硬解建不起来时兜底直喂显示层，不静默黑屏
            if displayLayer.isReadyForMoreMediaData || enqueuedFrames == 0 {
                displayLayer.enqueue(sample)
                enqueuedFrames += 1
            }
            return
        }
        var infoFlags = VTDecodeInfoFlags()
        let status = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: sample,
            flags: [._EnableAsynchronousDecompression],
            frameRefcon: nil, infoFlagsOut: &infoFlags)
        if status != noErr {
            lastDecodeStatus = status
            decodeErrors += 1
        }
    }

    fileprivate func handleDecoded(status: OSStatus, imageBuffer: CVImageBuffer?) {
        guard status == noErr, let pixel = imageBuffer else {
            if status != noErr {
                lastDecodeStatus = status
                decodeErrors += 1
            }
            return
        }
        decodedFrames += 1
        lastPixelBuffer = pixel
        if firstFrameAt == nil { firstFrameAt = Date() }
        if decodedFrames == 30 || decodedFrames == 90
            || (decodedFrames > 90 && decodedFrames % 150 == 0) {
            let probe = Self.brightnessProbe(pixel)
            brightnessText = probe.text + "（已解 \(decodedFrames) 帧时测）"
            if probe.avg >= 2, !brightNotified {
                brightNotified = true
                onBrightFrame?(probe.avg)
            }
            if decodedFrames >= 90, probe.avg < 2, !blackNotified, !brightNotified {
                blackNotified = true
                onBlackFrame?("解满 \(decodedFrames) 帧平均亮度 \(String(format: "%.1f", probe.avg))/255 纯黑")
            }
        }
        // 像素帧包成 sample 上屏，PTS 对齐显示层 timebase 并立即显示
        var format: CMVideoFormatDescription? = nil
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixel,
            formatDescriptionOut: &format) == noErr, let format else { return }
        let pts = timebase.map { CMTimebaseGetTime($0) } ?? CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 25),
                                        presentationTimeStamp: pts,
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer? = nil
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixel,
            formatDescription: format, sampleTiming: &timing,
            sampleBufferOut: &sample) == noErr, let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0),
                                     to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        if displayLayer.isReadyForMoreMediaData || enqueuedFrames == 0 {
            displayLayer.enqueue(sample)
            enqueuedFrames += 1
        } else {
            droppedFrames += 1
        }
    }

    /// 首帧平均亮度探针：BGRA 抽样统计，区分帧本身黑/显示层没上屏。
    static func brightnessProbe(_ pixel: CVPixelBuffer) -> (text: String, avg: Double) {
        CVPixelBufferLockBaseAddress(pixel, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
        let w = CVPixelBufferGetWidth(pixel)
        let h = CVPixelBufferGetHeight(pixel)
        guard let base = CVPixelBufferGetBaseAddress(pixel), w > 0, h > 0 else {
            return ("亮度探针：像素缓冲读不到（\(w)x\(h)）", 0)
        }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixel)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0.0, count = 0, nonBlack = 0
        var y = 0
        while y < h {
            var x = 0
            while x < w {
                let i = y * bytesPerRow + x * 4
                let lum = (Int(ptr[i + 2]) * 299 + Int(ptr[i + 1]) * 587
                           + Int(ptr[i]) * 114) / 1000
                sum += Double(lum); count += 1
                if lum > 16 { nonBlack += 1 }
                x += 16
            }
            y += 16
        }
        guard count > 0 else { return ("亮度探针：抽样为空", 0) }
        let avg = sum / Double(count)
        let pct = Int(Double(nonBlack) / Double(count) * 100)
        let verdict = avg < 2 ? "帧本身接近纯黑（服务器发黑帧/摄像头未唤醒）"
            : "帧有内容（若仍黑是显示层上屏问题）"
        return ("亮度探针：\(w)x\(h) 平均亮度 \(String(format: "%.1f", avg))/255，非黑像素 \(pct)% → \(verdict)", avg)
    }

    func refreshDiag() {
        guard let demuxer else { return }
        let p = demuxer.probe
        var lines: [String] = []
        let layerStatus: String
        switch displayLayer.status {
        case .unknown: layerStatus = "unknown"
        case .rendering: layerStatus = "rendering"
        case .failed: layerStatus = "failed"
        @unknown default: layerStatus = "other"
        }
        let b = displayLayer.bounds
        lines.append("显示层：状态 \(layerStatus)，已上屏 \(enqueuedFrames)，队列 \(frameQueue.count)，丢帧 \(droppedFrames)，bounds \(Int(b.width))x\(Int(b.height))，静音=\(isMuted)（AAC 未播）")
        lines.append("VT 硬解：已解像素帧 \(decodedFrames)，解码错误 \(decodeErrors)（最近状态码 \(lastDecodeStatus)）")
        lines.append(brightnessText)
        if let firstFrameAt {
            lines.append("首帧耗时：\(String(format: "%.1f", firstFrameAt.timeIntervalSince(loadStartedAt))) 秒")
        } else {
            lines.append("首帧：还没解出（已等 \(Int(Date().timeIntervalSince(loadStartedAt))) 秒）")
        }
        if let err = displayLayer.error as NSError? {
            lines.append("显示层错误：code \(err.code) \(err.localizedDescription)")
        }
        let dims = demuxer.dimensions.map { "\($0.0)x\($0.1)" } ?? "未知"
        lines.append("RTP 帧：视频帧 \(p.videoPES)，关键帧 \(p.keyframes)，产帧 \(demuxer.framesProduced)")
        lines.append("SPS/PPS：\(demuxer.spsPpsReady ? "已建格式描述 \(dims)" : "还没拿到")")
        if let f = p.ptsFirst, let l = p.ptsLast {
            lines.append("视频 PTS：首 \(String(format: "%.2f", f)) 尾 \(String(format: "%.2f", l))（跨度 \(String(format: "%.2f", l - f)) 秒）")
        }
        if stallNotified {
            lines.append("卡住检测：15 秒没解出帧，已自动重新取流")
        }
        diag = fetchDiag + lines
    }
}

/// VT 解码回调桥：回调在任意队列，跳回主线程交给 DisplayBox。
final class DecodeCallbackBox: @unchecked Sendable {
    weak var owner: DisplayBox?
    init(owner: DisplayBox) { self.owner = owner }
    func deliver(status: OSStatus, imageBuffer: CVImageBuffer?) {
        Task { @MainActor [weak owner] in
            owner?.handleDecoded(status: status, imageBuffer: imageBuffer)
        }
    }
}

/// 第十一版：猫眼原帧横躺（与相册封面同源），显示层顺时针 90° 旋转修正，
/// 容器改竖屏比例完整显示。旋转在 layer 层做，不动解码管线。
struct SampleBufferView: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    func makeUIView(context: Context) -> HostView {
        let v = HostView()
        v.backgroundColor = .black
        v.displayLayer = layer
        v.layer.addSublayer(layer)
        return v
    }
    func updateUIView(_ uiView: HostView, context: Context) {
        uiView.displayLayer = layer
        // 全屏/内嵌共用同一显示层：回来时重新挂回本视图
        if layer.superlayer !== uiView.layer {
            uiView.layer.addSublayer(layer)
        }
        uiView.setNeedsLayout()
    }
    final class HostView: UIView {
        var displayLayer: AVSampleBufferDisplayLayer?
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let displayLayer else { return }
            // 旋转 90° 后宽高互换：bounds 给横屏尺寸，position 居中
            displayLayer.bounds = CGRect(x: 0, y: 0,
                                         width: bounds.height,
                                         height: bounds.width)
            displayLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            displayLayer.transform = CATransform3DMakeRotation(.pi / 2, 0, 0, 1)
        }
    }
}

struct VideoView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var box = DisplayBox()
    @State private var snapshotNote = ""
    @State private var showUnlockConfirm = false
    @State private var showFullscreen = false
    @State private var showDiag = false
    // 第二十三版：占位/出图共用同一 frame 常量，外框严格同宽同高
    static let cardWidth: CGFloat = 320
    static let cardHeight: CGFloat = 320 * 16.0 / 9.0  // 568.9

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let url = model.hlsURL {
                        ZStack(alignment: .topLeading) {
                            SampleBufferView(layer: box.displayLayer)
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                Text(Self.clockText(context.date))
                                    .font(.subheadline.monospaced().bold())
                                    .foregroundStyle(.white)
                                    .shadow(color: .black, radius: 3)
                                    .padding(12)
                            }
                        }
                        .frame(width: Self.cardWidth, height: Self.cardHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        // 第二十一版：画面嵌进毛玻璃卡，与背景融合不突兀
                        .padding(6)
                        .frame(maxWidth: .infinity)
                        .glassCard(corner: 28)
                        .overlay(alignment: .bottomTrailing) {
                            Label("点画面全屏", systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.caption2.bold()).foregroundStyle(.white)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color.black.opacity(0.45), in: Capsule())
                                .padding(10)
                        }
                        .onTapGesture { showFullscreen = true }
                            .onAppear {
                                box.onStall = { model.videoNeedsNextAttempt(reason: "15 秒没解出帧") }
                                box.onBlackFrame = { model.videoNeedsNextAttempt(reason: $0) }
                                box.onBrightFrame = { model.videoBrightnessOK(avg: $0) }
                                box.load(url: url, generation: model.hlsGeneration)
                            }
                            .onChange(of: model.hlsGeneration) { _, _ in
                                if let u = model.hlsURL { box.load(url: u, generation: model.hlsGeneration) }
                            }
                    } else {
                        // 第二十三版：与出图状态同一 frame（320×568.9），
                        // 锁图在框内居中缩放，外框不跳。
                        ZStack {
                            Color.clear
                            LockIllustration()
                                .frame(height: 500)
                        }
                        .frame(width: Self.cardWidth, height: Self.cardHeight)
                            .padding(6)
                            .frame(maxWidth: .infinity)
                            .glassCard(corner: 28)
                    }

                    Button {
                        Task { await model.loadVideo() }
                    } label: {
                        Label(model.loadingVideo ? "取流中…" : "获取猫眼画面",
                              systemImage: "play.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(!model.hasCredentials || model.loadingVideo)

                    if model.hlsURL != nil {
                        HStack(spacing: 12) {
                            Button {
                                box.toggleMute()
                            } label: {
                                Label(box.isMuted ? "打开声音" : "静音",
                                      systemImage: box.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.subheadline)
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(Color.white.opacity(0.10), in: Capsule())
                            }
                            Button {
                                box.snapshotToPhotos { snapshotNote = $0 }
                            } label: {
                                Label("截图", systemImage: "camera.fill")
                                    .font(.subheadline)
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(Color.white.opacity(0.10), in: Capsule())
                            }
                            Spacer()
                            Label(model.unlocking ? "开锁中…" : "长按开锁",
                                  systemImage: "lock.open.fill")
                                .font(.subheadline.bold()).foregroundStyle(.primary)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(Color.white.opacity(0.14), in: Capsule())
                                .overlay(Capsule().stroke(.white.opacity(0.55), lineWidth: 0.8))
                                .onLongPressGesture(minimumDuration: 1.0) {
                                    if !model.unlocking { showUnlockConfirm = true }
                                }
                        }
                        if !snapshotNote.isEmpty {
                            Text(snapshotNote).font(.footnote)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !model.unlockMessage.isEmpty {
                            Text(model.unlockMessage).font(.footnote)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    if !model.videoMessage.isEmpty {
                        Text(model.videoMessage).font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            withAnimation { showDiag.toggle() }
                        } label: {
                            HStack {
                                Label("播放诊断", systemImage: "waveform.path.ecg")
                                    .font(.subheadline.bold())
                                Spacer()
                                Image(systemName: showDiag ? "chevron.up" : "chevron.down")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if showDiag {
                            ForEach(Array(model.videoDiag.enumerated()), id: \.offset) { _, line in
                                Text(line).font(.caption.monospaced())
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            ForEach(Array(box.diag.enumerated()), id: \.offset) { _, line in
                                Text(line).font(.caption.monospaced())
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(corner: 18)

                }
                .padding()
                .padding(.bottom, 110)
            }
            .themedBackground()
            .navigationTitle("视频猫眼")
            .toolbarBackground(.hidden, for: .navigationBar)
            .fullScreenCover(isPresented: $showFullscreen) {
                FullscreenVideoView(box: box, snapshotNote: $snapshotNote)
                    .environmentObject(model)
            }
            .alert("确认远程开锁？", isPresented: $showUnlockConfirm) {
                Button("取消", role: .cancel) {}
                Button("确认开锁", role: .destructive) {
                    Task { await model.remoteUnlock() }
                }
            } message: {
                Text("长按已触发。请确认门前是本人或可信的人，再点确认开锁。")
            }
        }
    }

    static func clockText(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return fmt.string(from: date)
    }
}


// MARK: - 视频全屏（第十一版）

/// 竖屏铺满、点画面退出；底部保留截图/长按开锁/关闭。
/// 防占屏：点触退出 + 3 分钟自动退出且不自动恢复（ DiPlay 教训）。
struct FullscreenVideoView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var box: DisplayBox
    @Binding var snapshotNote: String
    @State private var showUnlockConfirm = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            SampleBufferView(layer: box.displayLayer)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }
            VStack {
                HStack {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(VideoView.clockText(context.date))
                            .font(.subheadline.monospaced().bold())
                            .foregroundStyle(.white)
                            .shadow(color: .black, radius: 3)
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2).foregroundStyle(.white)
                    }
                }
                Spacer()
                if !snapshotNote.isEmpty {
                    Text(snapshotNote).font(.footnote).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.black.opacity(0.5), in: Capsule())
                }
                if !model.unlockMessage.isEmpty {
                    Text(model.unlockMessage).font(.footnote).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.black.opacity(0.5), in: Capsule())
                }
                HStack(spacing: 12) {
                    Button {
                        box.snapshotToPhotos { snapshotNote = $0 }
                    } label: {
                        Label("截图", systemImage: "camera.fill")
                            .font(.subheadline.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(Color.white.opacity(0.22), in: Capsule())
                    }
                    Spacer()
                    Text("点画面退出")
                        .font(.caption).foregroundStyle(.white.opacity(0.8))
                    Spacer()
                    Label(model.unlocking ? "开锁中…" : "长按开锁",
                          systemImage: "lock.open.fill")
                        .font(.subheadline.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color.white.opacity(0.22), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.55), lineWidth: 0.8))
                        .onLongPressGesture(minimumDuration: 1.0) {
                            if !model.unlocking { showUnlockConfirm = true }
                        }
                }
            }
            .padding()
        }
        .statusBarHidden(true)
        .task {
            // 3 分钟自动退出，不自动恢复，防占屏锁死
            try? await Task.sleep(nanoseconds: 180_000_000_000)
            if !Task.isCancelled { dismiss() }
        }
        .alert("确认远程开锁？", isPresented: $showUnlockConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认开锁", role: .destructive) {
                Task { await model.remoteUnlock() }
            }
        } message: {
            Text("长按已触发。请确认门前是本人或可信的人，再点确认开锁。")
        }
    }
}

// MARK: - 诊断

struct DiagView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
            ScrollView {
                VStack(spacing: 12) {
                    Button {
                        Task { await model.runDiagnostics() }
                    } label: {
                        Label(model.diagRunning ? "诊断中…" : "一键诊断（17 项）",
                              systemImage: "stethoscope")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(model.diagRunning)

                    ForEach(model.diagItems) { item in
                        DiagRow(item: item)
                    }
                }
                .padding()
            }
            .themedBackground()
            .navigationTitle("诊断")
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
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
                    NavigationLink {
                        DiagView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "stethoscope").foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("一键诊断（17 项）").font(.headline)
                                    .foregroundStyle(.primary)
                                Text("接口通断与关锁来源探针").font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding()
                        .glassCard(corner: 26)
                    }
                    .buttonStyle(.plain)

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
                            savedNote = model.saveCredentials(accessID: inputID,
                                                  secret: inputSecret,
                                                  deviceID: inputDevice)
                            inputID = ""; inputSecret = ""; inputDevice = ""

                        } label: {
                            Label("保存到本机", systemImage: "square.and.arrow.down.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        if !savedNote.isEmpty {
                            Text(savedNote).font(.footnote).foregroundStyle(savedNote.contains("失败") ? .red : .green)
                        }
                    }

                    sectionCard(title: "当前已保存（打码显示，可截图）", icon: "eye.slash.fill") {
                        infoRow("Access ID", Mask.middle(model.accessID))
                        divider
                        infoRow("Access Secret", model.hasSecret ? "已保存 ••••" : "（未填）")
                        divider
                        infoRow("Device ID", Mask.middle(model.deviceID))
                        divider
                        infoRow("Keychain 状态", model.credentialStatus)
                        divider
                        infoRow("数据中心", "中国 openapi.tuyacn.com")
                        divider
                        infoRow("版本", "第二十三版 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))")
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
                    }
                }
                .padding()
            }
            .themedBackground()
            .navigationTitle("设置")
            .toolbarBackground(.hidden, for: .navigationBar)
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

extension View {
    /// 每页自带主题背景（第十六版）：背景铺在页面自身之下、忽略安全区全屏，
    /// 各页几何一致，push/pop 时两页背景对齐不闪；预设/自定义/深浅由 WarmBackground 读。
    func themedBackground() -> some View {
        background(WarmBackground())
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
                LinearGradient(colors: [Color(red: 0.10, green: 0.09, blue: 0.12),
                                        Color(red: 0.07, green: 0.07, blue: 0.10),
                                        Color(red: 0.05, green: 0.05, blue: 0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                LinearGradient(colors: [Color(red: 1.0, green: 0.98, blue: 0.95),
                                        Color(red: 0.99, green: 0.95, blue: 0.90),
                                        Color(red: 0.97, green: 0.92, blue: 0.86)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            RadialGradient(colors: [glows[0].opacity(scheme == .dark ? 0.95 : 0.72), .clear],
                           center: .topTrailing, startRadius: 10, endRadius: 560)
            RadialGradient(colors: [glows[1].opacity(scheme == .dark ? 0.80 : 0.66), .clear],
                           center: .init(x: 0.12, y: 0.55), startRadius: 10, endRadius: 520)
            RadialGradient(colors: [glows[2].opacity(scheme == .dark ? 0.68 : 0.55), .clear],
                           center: .bottomTrailing, startRadius: 10, endRadius: 540)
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
                    .stroke(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.95 : 1.0),
                                                    .white.opacity(0.12)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 0.8)
            )
            .shadow(color: Color(red: 0.40, green: 0.20, blue: 0.08).opacity(scheme == .dark ? 0.14 : 0.08),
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
            content.background(Color.white.opacity(scheme == .dark ? 0.04 : 0.18),
                               in: RoundedRectangle(cornerRadius: corner))
        }
    }
}

extension View {
    func glassCard(corner: CGFloat = 24) -> some View {
        modifier(GlassCardModifier(corner: corner))
    }
}

/// 玻璃图标圆底（第十八版）：图标本身始终白色，不再随主题变色；
/// 周边保留液态玻璃圆底+描边。白色图标加一层淡暗影，浅色背景上也不糊。
struct GlassIcon: View {
    let icon: String
    var size: CGFloat = 46
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.45), radius: 3, y: 1)
            .frame(width: size, height: size)
            .modifier(GlassCircleModifier(scheme: scheme))
            .overlay(
                Circle().stroke(
                    LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.15)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.8))
    }
}

struct GlassCircleModifier: ViewModifier {
    var scheme: ColorScheme
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.clear, in: Circle())
        } else {
            content.background(Color.white.opacity(scheme == .dark ? 0.06 : 0.22),
                               in: Circle())
        }
    }
}

