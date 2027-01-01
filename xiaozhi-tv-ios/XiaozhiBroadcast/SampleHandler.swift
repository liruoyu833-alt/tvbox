import ReplayKit
import VideoToolbox
import CoreMedia
import CoreVideo
import Network
import Foundation

// MARK: - 小智多屏 Broadcast Upload Extension（整屏镜像到车机桥接）
// ReplayKit 整屏采集 → VTPixelTransfer 缩放（长边 1280/1920）→ VideoToolbox H.264
// （约 30fps、关键帧间隔 2 秒、无 B 帧）→ TCP 推到车机桥接 com.zhi.bridge:27183。
// 协议帧头 16 字节大端：magic "XZBR" + type(1) + flags(1) + reserved(2)
//   + payload 长度(4) + 时间戳 ms 低 32 位(4)；type 1=配置(SPS/PPS AnnexB)
//   2=视频帧 AnnexB(flags bit0=关键帧) 3=心跳 4=结束。
// 带应用声音：audioApp → AAC-LC 原生采样率立体声 256kbps（type5/6）；麦克风不采。
// 连接失败用 finishBroadcastWithError
// 明说并结束广播，不假装在投；日志写 App Group 容器，主 App 投屏页可查。

final class SampleHandler: RPBroadcastSampleHandler {
    private let q = DispatchQueue(label: "xz.broadcast")
    private var config = BridgeShared.Config()
    private var connection: NWConnection?
    private var connectionReady = false
    private var finished = false
    private var connectDeadlineWork: DispatchWorkItem?
    private var heartbeat: DispatchSourceTimer?

    private var encoder: VTCompressionSession?
    private var transfer: VTPixelTransferSession?
    private var destPool: CVPixelBufferPool?
    private var sourceSize = CGSize.zero
    private var targetSize = CGSize.zero
    private var lastSPSPPS = Data()
    private var needKeyframe = true
    private var pendingFrames = 0
    private var inFlightBytes = 0
    private var frameCount = 0
    private var droppedCount = 0
    private var loggedAudioIgnore = false
    private let audioEncoder = AACEncoder()
    private var audioFrameCount = 0
    private var audioConfigSent = false
    private var loggedTransferFallback = false
    private var startedAt = Date()
    // 自适应档位：0=配置档 1=码率降至55% 2=降至720p长边/2.5Mbps
    private var adaptLevel = 0
    private var goodSince: Date?
    private var lastAdaptCheck = Date()
    private var dropsAtLastCheck = 0
    private var currentBitrate = 8_000_000
    private var currentLongSide = 1920
    private var usingHighProfile = false

    private func log(_ s: String) {
        BridgeShared.appendLog(s)
        NSLog("[XiaozhiBroadcast] %@", s)
    }

    // MARK: 生命周期
    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        startedAt = Date()
        let loaded = BridgeShared.readConfig()
        config = loaded.config
        log("广播开始：目标 \(config.carIP):\(BridgeShared.bridgePort)，"
            + "\(config.resolutionLabel)（长边 \(config.longSide)）"
            + " \(config.fps)fps \(config.bitrate / 1_000_000)Mbps，配置来源：\(loaded.source)")
        guard BridgeShared.isValidIPv4(config.carIP) else {
            failBroadcast("车机地址不对（\(config.carIP)），先在小智多屏投屏页连接车机、打开桥接，再重新开始广播")
            return
        }
        currentBitrate = config.bitrate
        currentLongSide = config.longSide
        audioEncoder.onLog = { [weak self] msg in self?.log(msg) }
        audioEncoder.onFrame = { [weak self] data in
            guard let self, self.connectionReady, !self.finished else { return }
            if self.inFlightBytes > 384 * 1024 { return } // 背压丢音频保画面（在途上限约0.4秒）
            if !self.audioConfigSent || self.audioFrameCount % 250 == 0 {
                self.audioConfigSent = true
                // type5 payload = ASC(2字节) + 输入格式描述 UTF8（桥接 HUD 显示）
                var payload = self.audioEncoder.configASC
                payload.append(Data(self.audioEncoder.formatDesc.utf8))
                self.sendFrame(type: .audioConfig, flags: 0,
                               payload: payload,
                               timestampMs: self.elapsedMs())
            }
            self.sendFrame(type: .audio, flags: 0, payload: data,
                           timestampMs: self.elapsedMs())
            self.audioFrameCount += 1
            if self.audioFrameCount == 1 {
                self.log("首个音频帧已推（AAC \(data.count) 字节）")
            }
        }
        connect()
        startHeartbeat()
    }

    override func broadcastPaused() {
        log("广播暂停（已推 \(frameCount) 帧，丢弃 \(droppedCount) 帧）")
    }

    override func broadcastResumed() {
        q.async { self.needKeyframe = true }
        log("广播恢复，下一帧强制关键帧")
    }

    override func broadcastFinished() {
        q.sync {
            guard !finished else { return }
            finished = true
            if connectionReady {
                sendFrame(type: .end, flags: 0, payload: Data(),
                          timestampMs: elapsedMs())
            }
            heartbeat?.cancel(); heartbeat = nil
            connectDeadlineWork?.cancel(); connectDeadlineWork = nil
            if let encoder { VTCompressionSessionInvalidate(encoder) }
            encoder = nil
            audioEncoder.reset()
            connection?.cancel(); connection = nil
            connectionReady = false
        }
        log("广播结束：共推 \(frameCount) 帧，丢弃 \(droppedCount) 帧，"
            + "时长 \(Int(Date().timeIntervalSince(startedAt))) 秒")
    }

    private func elapsedMs() -> UInt32 {
        UInt32(truncatingIfNeeded: Int64(Date().timeIntervalSince(startedAt) * 1000))
    }

    /// 连接/编码硬失败：结束广播并把原因弹给用户，不假装在投
    private func failBroadcast(_ message: String) {
        log("广播失败：\(message)")
        q.async {
            guard !self.finished else { return }
            self.finished = true
            self.heartbeat?.cancel(); self.heartbeat = nil
            self.connectDeadlineWork?.cancel(); self.connectDeadlineWork = nil
            if let encoder = self.encoder {
                VTCompressionSessionInvalidate(encoder)
            }
            self.encoder = nil
            self.connection?.cancel(); self.connection = nil
            self.connectionReady = false
        }
        finishBroadcastWithError(NSError(
            domain: "com.zhi.xiaozhitv.broadcast", code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]))
    }

    // MARK: TCP 连接（强制 WiFi：车机固定地址不在手机 WiFi 子网内，
    // 默认路由可能走蜂窝致黑洞，与主 App ADB 连接同一处理）
    private func connect() {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.requiredInterfaceType = .wifi
        params.prohibitedInterfaceTypes = [.cellular]
        let c = NWConnection(
            host: NWEndpoint.Host(config.carIP),
            port: NWEndpoint.Port(rawValue: BridgeShared.bridgePort)!,
            using: params)
        connection = c
        c.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            // 回调在 q 上
            switch state {
            case .ready:
                self.connectionReady = true
                self.needKeyframe = true
                self.lastSPSPPS = Data()
                self.connectDeadlineWork?.cancel()
                self.log("已连上车机桥接 \(self.config.carIP):\(BridgeShared.bridgePort)，开始推流")
            case .waiting(let e):
                self.log("连接等待中：\(e.localizedDescription)（确认 iPhone 连着车机热点、车机桥接已打开）")
            case .failed(let e):
                if !self.finished {
                    self.failBroadcast(
                        "连不上车机桥接 \(self.config.carIP):\(BridgeShared.bridgePort)"
                        + "（\(e.localizedDescription)）。确认车机上「小智桥接」已打开、"
                        + "iPhone 连着车机热点，再重新开始广播")
                }
            case .cancelled:
                break
            default:
                break
            }
        }
        c.start(queue: q)
        // 6 秒还没 ready（桥接没开/地址不对/没连热点）就明说结束，不无限假装
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.connectionReady, !self.finished else { return }
            self.failBroadcast(
                "连接车机桥接 \(self.config.carIP):\(BridgeShared.bridgePort) 超时。"
                + "确认车机上「小智桥接」已打开且在等待连接、iPhone 连着车机热点，"
                + "再重新开始广播")
        }
        connectDeadlineWork = work
        q.asyncAfter(deadline: .now() + 6, execute: work)
    }

    private func startHeartbeat() {
        let timer = DispatchSource.makeTimerSource(queue: q)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            guard let self, self.connectionReady, !self.finished else { return }
            self.sendFrame(type: .heartbeat, flags: 0, payload: Data(),
                           timestampMs: self.elapsedMs())
            self.adaptCheck()
            let levelName = ["配置档", "降码率", "降720p"][self.adaptLevel]
            let stats = "档位 \(self.config.resolutionLabel)·\(levelName) "
                + "\(Int(self.targetSize.width))x\(Int(self.targetSize.height)) "
                + "\(String(format: "%.1f", Double(self.currentBitrate) / 1_000_000))Mbps "
                + "丢帧\(self.droppedCount) 在途\(self.inFlightBytes / 1024)KB"
            self.sendFrame(type: .stats, flags: 0,
                           payload: Data(stats.utf8),
                           timestampMs: self.elapsedMs())
        }
        timer.resume()
        heartbeat = timer
    }

    /// 网络自适应：发送阻塞（在途大/丢帧多）自动降档，持续顺畅 10 秒升回。
    private func adaptCheck() {
        let now = Date()
        guard now.timeIntervalSince(lastAdaptCheck) >= 2 else { return }
        let drops = droppedCount - dropsAtLastCheck
        dropsAtLastCheck = droppedCount
        lastAdaptCheck = now
        let congested = inFlightBytes > 512 * 1024 || drops >= 15
        if congested {
            goodSince = nil
            if adaptLevel < 2 {
                adaptLevel += 1
                applyAdaptLevel()
                log("网络拥堵（在途 \(inFlightBytes / 1024)KB，2秒丢 \(drops) 帧），自动降档到 level \(adaptLevel)")
            }
        } else if adaptLevel > 0 {
            if goodSince == nil { goodSince = now }
            if let since = goodSince, now.timeIntervalSince(since) >= 10 {
                adaptLevel -= 1
                goodSince = nil
                applyAdaptLevel()
                log("网络恢复，升回 level \(adaptLevel)")
            }
        }
    }

    private func applyAdaptLevel() {
        switch adaptLevel {
        case 0:
            currentBitrate = config.bitrate
            currentLongSide = config.longSide
        case 1:
            currentBitrate = max(1_500_000, config.bitrate * 55 / 100)
            currentLongSide = config.longSide
        default:
            currentBitrate = 2_500_000
            currentLongSide = min(config.longSide, 1280)
        }
        if let encoder {
            VTSessionSetProperty(encoder, key: kVTCompressionPropertyKey_AverageBitRate,
                                 value: NSNumber(value: currentBitrate))
            setDataRateLimit(encoder)
        }
        // 分辨率档变化需重建编码器（下一帧 ensureEncoder 按新长边建）
        needKeyframe = true
    }

    private func setDataRateLimit(_ session: VTCompressionSession) {
        // 1 秒窗口内最多 1.25 倍平均码率，削关键帧突发、防发送队列积压延迟
        let limit = [NSNumber(value: currentBitrate / 8 * 5 / 4), NSNumber(value: 1)]
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_DataRateLimits,
                             value: limit as CFArray)
    }

    // MARK: 样本处理
    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer,
                                      with sampleBufferType: RPSampleBufferType) {
        switch sampleBufferType {
        case .video:
            handleVideo(sampleBuffer)
        case .audioApp:
            // 编码在 q 上与视频发送串行，音频帧小不堵画面
            q.async { [weak self] in
                guard let self, !self.finished, self.connectionReady else { return }
                self.audioEncoder.feed(sampleBuffer)
            }
        case .audioMic:
            if !loggedAudioIgnore {
                loggedAudioIgnore = true
                log("收到麦克风样本：默认不采麦克风，只推应用声音")
            }
        @unknown default:
            break
        }
    }

    private func handleVideo(_ sampleBuffer: CMSampleBuffer) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        // 编码队列积压时丢帧保实时（扩展内存上限紧，不能无限排队）
        q.async { [weak self] in
            guard let self, !self.finished else { return }
            if self.pendingFrames >= 2 {
                self.droppedCount += 1
                return
            }
            self.pendingFrames += 1
            self.encode(pixelBuffer: pixelBuffer,
                        pts: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        }
    }

    private func targetSize(for source: CGSize) -> CGSize {
        let longSide = max(source.width, source.height)
        guard longSide > 0 else { return source }
        let scale = min(1.0, CGFloat(currentLongSide) / longSide)
        func even(_ v: CGFloat) -> CGFloat {
            // 宽高对齐 16（宏块整数倍）：部分车机硬解对非 16 对齐尺寸
            // stride/crop 处理有 bug，会花屏；宁可轻微拉伸也要对齐。
            max(16, (v * scale / 16).rounded() * 16)
        }
        return CGSize(width: even(source.width), height: even(source.height))
    }

    private func ensureEncoder(source: CGSize) -> Bool {
        let target = targetSize(for: source)
        if encoder != nil, sourceSize == source, targetSize == target {
            return true
        }
        if let encoder { VTCompressionSessionInvalidate(encoder) }
        encoder = nil
        destPool = nil
        sourceSize = source
        targetSize = target
        lastSPSPPS = Data()
        needKeyframe = true

        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(target.width), height: Int32(target.height),
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &session)
        guard status == noErr, let session else {
            log("创建 H.264 编码器失败：OSStatus \(status)（\(Int(target.width))x\(Int(target.height))）")
            return false
        }
        func setProp(_ key: CFString, _ value: CFTypeRef) {
            VTSessionSetProperty(session, key: key, value: value)
        }
        setProp(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        setProp(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        // High Profile 同码率清晰度更好；车机硬解普遍支持，设置失败回退 Baseline
        let profStatus = VTSessionSetProperty(
            session, key: kVTCompressionPropertyKey_ProfileLevel,
            value: kVTProfileLevel_H264_High_AutoLevel)
        usingHighProfile = profStatus == noErr
        if !usingHighProfile {
            setProp(kVTCompressionPropertyKey_ProfileLevel,
                    kVTProfileLevel_H264_Baseline_AutoLevel)
        }
        // 色彩明确 BT.709 limited range 并写入 SPS VUI：
        // 不写时编码端/解码端对 601/709 与 full/limited 猜测不一致会偏色（紫屏嫌疑之一）
        setProp(kVTCompressionPropertyKey_ColorPrimaries,
                kCVImageBufferColorPrimaries_ITU_R_709_2)
        setProp(kVTCompressionPropertyKey_TransferFunction,
                kCVImageBufferTransferFunction_ITU_R_709_2)
        setProp(kVTCompressionPropertyKey_YCbCrMatrix,
                kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        setProp(kVTCompressionPropertyKey_AverageBitRate,
                NSNumber(value: currentBitrate))
        setDataRateLimit(session)
        setProp(kVTCompressionPropertyKey_ExpectedFrameRate,
                NSNumber(value: config.fps))
        // 关键帧间隔 2 秒：关键帧最吃码率，拉长间隔同码率画面更清晰；
        // 丢帧时 needKeyframe 立即强制关键帧恢复，不等间隔到。
        setProp(kVTCompressionPropertyKey_MaxKeyFrameInterval,
                NSNumber(value: config.fps * 2))
        setProp(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration,
                NSNumber(value: 2.0))
        VTCompressionSessionPrepareToEncodeFrames(session)
        encoder = session

        if transfer == nil {
            var t: VTPixelTransferSession?
            if VTPixelTransferSessionCreate(
                allocator: kCFAllocatorDefault,
                pixelTransferSessionOut: &t) == noErr, let t {
                VTSessionSetProperty(
                    t, key: kVTPixelTransferPropertyKey_ScalingMode,
                    value: kVTScalingMode_Normal)
                transfer = t
            }
        }
        // 目标尺寸像素池（BGRA，与 ReplayKit 样本一致）
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(target.width),
            kCVPixelBufferHeightKey as String: Int(target.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil,
                                attrs as CFDictionary, &pool)
        destPool = pool
        log("编码器就绪：源 \(Int(source.width))x\(Int(source.height)) → "
            + "\(Int(target.width))x\(Int(target.height))，\(config.fps)fps，"
            + "关键帧间隔 2 秒，\(usingHighProfile ? "High" : "Baseline")，\(currentBitrate / 1_000_000)Mbps")
        return true
    }

    private func encode(pixelBuffer: CVPixelBuffer, pts: CMTime) {
        // pendingFrames 在编码完成回调/提前返回时递减，积压时 handleVideo 丢帧
        guard connectionReady else {
            pendingFrames = max(0, pendingFrames - 1)
            // 还没连上桥接：不编码不排队，连上后强制关键帧从干净画面开始
            droppedCount += 1
            return
        }
        // 背压：网络发不出去时丢非关键帧保实时，积压超限强制下一帧关键帧
        if inFlightBytes > 512 * 1024 {
            pendingFrames = max(0, pendingFrames - 1)
            droppedCount += 1
            needKeyframe = true
            if droppedCount % 60 == 1 {
                log("网络背压丢帧中（累计丢弃 \(droppedCount) 帧，在途 \(inFlightBytes / 1024)KB）")
            }
            return
        }
        let source = CGSize(width: CVPixelBufferGetWidth(pixelBuffer),
                            height: CVPixelBufferGetHeight(pixelBuffer))
        guard ensureEncoder(source: source), let encoder else {
            pendingFrames = max(0, pendingFrames - 1)
            return
        }

        var toEncode = pixelBuffer
        if sourceSize != targetSize, let transfer, let destPool {
            var dest: CVPixelBuffer?
            if CVPixelBufferPoolCreatePixelBuffer(
                kCFAllocatorDefault, destPool, &dest) == kCVReturnSuccess,
               let dest,
               VTPixelTransferSessionTransferImage(
                transfer, from: pixelBuffer, to: dest) == noErr {
                CVBufferSetAttachment(dest, kCVImageBufferColorPrimariesKey,
                    kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
                CVBufferSetAttachment(dest, kCVImageBufferTransferFunctionKey,
                    kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
                CVBufferSetAttachment(dest, kCVImageBufferYCbCrMatrixKey,
                    kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
                toEncode = dest
            } else if !loggedTransferFallback {
                loggedTransferFallback = true
                log("缩放失败，退回源尺寸直编（画面仍推，码率可能偏高）")
            }
        }
        let forceKey = needKeyframe
        needKeyframe = false
        let frameProps: CFDictionary? = forceKey
            ? [kVTEncodeFrameOptionKey_ForceKeyFrame as String: true] as CFDictionary
            : nil
        let duration = CMTime(value: 1, timescale: CMTimeScale(config.fps))
        var infoFlags = VTEncodeInfoFlags()
        let status = VTCompressionSessionEncodeFrame(
            encoder, imageBuffer: toEncode,
            presentationTimeStamp: pts, duration: duration,
            frameProperties: frameProps, infoFlagsOut: &infoFlags
        ) { [weak self] status, _, sampleBuffer in
            guard let self else { return }
            self.q.async {
                self.pendingFrames = max(0, self.pendingFrames - 1)
            }
            if status != noErr {
                self.log("编码失败：OSStatus \(status)")
                return
            }
            guard let sampleBuffer else { return }
            self.q.async { self.sendEncoded(sampleBuffer) }
        }
        if status != noErr {
            pendingFrames = max(0, pendingFrames - 1)
            log("提交编码失败：OSStatus \(status)")
            needKeyframe = true
        }
    }

    // MARK: Annex B 转换与发送（均在 q 上）
    private func sendEncoded(_ sampleBuffer: CMSampleBuffer) {
        guard connectionReady, !finished else { return }
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            return
        }
        // SPS/PPS 配置帧：首次/变化时先发
        var spspps = Data()
        var paramCount = 0
        var nalHeaderLen: Int32 = 0
        var ptr: UnsafePointer<UInt8>?
        var size = 0
        let firstStatus = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            format, parameterSetIndex: 0, parameterSetPointerOut: &ptr,
            parameterSetSizeOut: &size, parameterSetCountOut: &paramCount,
            nalUnitHeaderLengthOut: &nalHeaderLen)
        if firstStatus == noErr {
            for i in 0..<paramCount {
                var p: UnsafePointer<UInt8>?
                var s = 0
                if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    format, parameterSetIndex: i, parameterSetPointerOut: &p,
                    parameterSetSizeOut: &s, parameterSetCountOut: nil,
                    nalUnitHeaderLengthOut: nil) == noErr, let p, s > 0 {
                    spspps.append(contentsOf: [0, 0, 0, 1])
                    spspps.append(Data(bytes: p, count: s))
                }
            }
        }
        // 与音频同一基准（广播开始起算），桥接可算音画差
        let tsMs = elapsedMs()
        let frameIsKey = Self.isKeyframe(sampleBuffer)
        if !spspps.isEmpty, spspps != lastSPSPPS || frameIsKey {
            // 每个关键帧前重发 SPS/PPS：桥接端丢帧/重建解码器后
            // 靠下一关键帧即可自恢复，不依赖只发过一次的配置。
            lastSPSPPS = spspps
            sendFrame(type: .config, flags: 0, payload: spspps,
                      timestampMs: tsMs)
        }
        // AVCC（长度前缀）→ Annex B（起始码）
        guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else {
            return
        }
        let total = CMBlockBufferGetDataLength(block)
        guard total > 0 else { return }
        var raw = Data(count: total)
        let copyStatus = raw.withUnsafeMutableBytes { buf -> OSStatus in
            guard let base = buf.baseAddress else { return -1 }
            return CMBlockBufferCopyDataBytes(
                block, atOffset: 0, dataLength: total,
                destination: base)
        }
        guard copyStatus == noErr else {
            log("读取编码数据失败：OSStatus \(copyStatus)")
            return
        }
        let headerLen = max(1, min(4, Int(nalHeaderLen == 0 ? 4 : nalHeaderLen)))
        var annexB = Data()
        annexB.reserveCapacity(total + 64)
        var offset = 0
        while offset + headerLen <= total {
            var nalLen = 0
            for i in 0..<headerLen {
                nalLen = (nalLen << 8) | Int(raw[offset + i])
            }
            offset += headerLen
            guard nalLen > 0, offset + nalLen <= total else {
                log("NAL 长度异常（\(nalLen)），本帧丢弃")
                return
            }
            annexB.append(contentsOf: [0, 0, 0, 1])
            annexB.append(raw.subdata(in: offset..<(offset + nalLen)))
            offset += nalLen
        }
        guard !annexB.isEmpty else { return }
        let isKeyframe = frameIsKey
        if isKeyframe, !spspps.isEmpty {
            // 关键帧 payload 内再带一份 SPS/PPS（Annex B 内嵌），
            // 与配置帧双保险，硬解任一路径都能拿到参数集。
            annexB = spspps + annexB
        }
        sendFrame(type: .video, flags: isKeyframe ? 1 : 0,
                  payload: annexB, timestampMs: tsMs)
        frameCount += 1
        if frameCount == 1 {
            log("首帧已推（\(annexB.count) 字节，关键帧=\(isKeyframe)）")
        } else if frameCount % 900 == 0 {
            log("已推 \(frameCount) 帧，丢弃 \(droppedCount) 帧")
        }
    }

    private static func isKeyframe(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer, createIfNecessary: false) as? [[String: Any]],
              let first = attachments.first else {
            return true
        }
        if let notSync = first[kCMSampleAttachmentKey_NotSync as String] as? Bool {
            return !notSync
        }
        return true
    }

    private func sendFrame(type: BridgeShared.FrameType, flags: UInt8,
                           payload: Data, timestampMs: UInt32) {
        guard let connection else { return }
        var frame = Data()
        frame.reserveCapacity(16 + payload.count)
        frame.append(contentsOf: [UInt8]("XZBR".utf8))
        frame.append(type.rawValue)
        frame.append(flags)
        frame.append(contentsOf: [0, 0])  // reserved
        func be32(_ v: UInt32) {
            frame.append(UInt8((v >> 24) & 0xff))
            frame.append(UInt8((v >> 16) & 0xff))
            frame.append(UInt8((v >> 8) & 0xff))
            frame.append(UInt8(v & 0xff))
        }
        be32(UInt32(payload.count))
        be32(timestampMs)
        frame.append(payload)
        inFlightBytes += frame.count
        let byteCount = frame.count
        connection.send(content: frame, completion: .contentProcessed {
            [weak self] error in
            guard let self else { return }
            // 回调在 q 上
            self.inFlightBytes = max(0, self.inFlightBytes - byteCount)
            if let error, !self.finished, type != .end {
                self.failBroadcast(
                    "推流连接中断（\(error.localizedDescription)）。"
                    + "确认车机桥接还在运行、iPhone 还连着车机热点，再重新开始广播")
            }
        })
    }
}

// MARK: - AAC-LC 音频编码（应用声音 audioApp；麦克风不采）
// ReplayKit 音频样本（LPCM，格式随系统）→ 转 Int16 立体声交织 →
// AudioConverter 编 AAC-LC 原生采样率立体声 256kbps（不重采样保音质）
// → XZBR type5 配置(ASC)+type6 裸帧。
import AudioToolbox

final class AACEncoder {
    private var converter: AudioConverterRef?
    private var inputRate: Double = 0
    private var pcm = Data()            // Int16 立体声交织累积
    private var chunk = Data()          // 当前喂给 converter 的一块（回调期间保活）
    private var chunkOffset = 0
    private(set) var configASC = Data([0x11, 0x90]) // LC / 48kHz(index3) / 立体声占位（首帧前按实际采样率更新）
    private(set) var formatDesc = "输入格式未知"
    var onFrame: ((Data) -> Void)?
    var onLog: ((String) -> Void)?

    func reset() {
        if let converter { AudioConverterDispose(converter) }
        converter = nil
        inputRate = 0
        pcm.removeAll()
    }

    /// AAC 采样率索引表（ASC 用）；不支持的采样率回退 48kHz 重采样
    private static let aacRates: [Double] = [96000, 88200, 64000, 48000, 44100,
        32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]

    private func ensureConverter(rate: Double) -> Bool {
        if converter != nil, inputRate == rate { return true }
        reset()
        inputRate = rate
        // 原生采样率直编不重采样（44.1→48k 重采样是音质差来源之一）
        let freqIdx = Self.aacRates.firstIndex(of: rate) ?? 3
        let outRate = Self.aacRates[freqIdx]
        // ASC：AAC-LC(2) 5bit + freqIdx 4bit + 声道(2) 4bit + 3bit 0
        let asc0 = UInt8((2 << 3) | (freqIdx >> 1))
        let asc1 = UInt8(((freqIdx & 1) << 7) | (2 << 3))
        configASC = Data([asc0, asc1])
        var inDesc = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var outDesc = AudioStreamBasicDescription(
            mSampleRate: outRate, mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 2, // MPEG4ObjectID AAC_LC
            mBytesPerPacket: 0, mFramesPerPacket: 1024, mBytesPerFrame: 0,
            mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        var conv: AudioConverterRef?
        let st = AudioConverterNew(&inDesc, &outDesc, &conv)
        guard st == noErr, let conv else {
            onLog?("创建 AAC 编码器失败：OSStatus \(st)")
            return false
        }
        var bitrate: UInt32 = 256_000
        AudioConverterSetProperty(conv, kAudioConverterEncodeBitRate,
                                  UInt32(MemoryLayout<UInt32>.size), &bitrate)
        converter = conv
        onLog?("AAC 编码器就绪：输入 \(Int(rate))Hz → AAC-LC \(Int(outRate))Hz 立体声 256kbps")
        return true
    }

    /// 喂一个 ReplayKit 音频样本；攒够 1024 帧编一包 AAC，经 onFrame 回调。
    func feed(_ sampleBuffer: CMSampleBuffer) {
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(format)
        else { return }
        let asbd = asbdPtr.pointee
        guard asbd.mFormatID == kAudioFormatLinearPCM, asbd.mSampleRate > 0 else {
            onLog?("音频样本格式不支持（formatID=\(asbd.mFormatID)），声音跳过")
            return
        }
        // 记录实际 ASBD（ReplayKit audioApp 实测为大端 Int16，字节序必须按 flag 判断）
        let endian = asbd.mFormatFlags & kAudioFormatFlagIsBigEndian != 0 ? "大端" : "小端"
        let kind = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0 ? "Float" : "Int"
        let inter = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? "分声道" : "交织"
        let desc = "输入 \(Int(asbd.mSampleRate))Hz \(asbd.mChannelsPerFrame)声道 "
            + "\(kind)\(asbd.mBitsPerChannel) \(endian) \(inter) flags=0x\(String(asbd.mFormatFlags, radix: 16))"
        if desc != formatDesc {
            formatDesc = desc
            onLog?("音频样本格式：\(desc)")
        }
        guard ensureConverter(rate: asbd.mSampleRate) else { return }
        guard let stereo = Self.toStereoInt16(sampleBuffer, asbd: asbd) else { return }
        pcm.append(stereo)
        let frameBytes = 1024 * 4
        while pcm.count >= frameBytes {
            chunk = pcm.prefix(frameBytes)
            pcm.removeFirst(frameBytes)
            encodeChunk()
        }
        // 防积压：超过约 0.5 秒未编数据直接丢旧保实时
        if pcm.count > 48000 * 4 * 15 / 100 {
            pcm.removeFirst(pcm.count - 48000 * 4 * 15 / 100)
        }
    }

    private func encodeChunk() {
        guard let converter else { return }
        chunkOffset = 0
        var outBuf = [UInt8](repeating: 0, count: 8192)
        var packetDesc = AudioStreamPacketDescription()
        var ioPackets: UInt32 = 1
        let ablPtr = AudioBufferList.allocate(maximumBuffers: 1)
        defer { free(ablPtr.unsafeMutablePointer) }
        let status: OSStatus = outBuf.withUnsafeMutableBytes { raw -> OSStatus in
            ablPtr.count = 1
            ablPtr[0] = AudioBuffer(
                mNumberChannels: 2,
                mDataByteSize: UInt32(raw.count),
                mData: raw.baseAddress)
            return AudioConverterFillComplexBuffer(
                converter,
                { _, ioPacketsPtr, ioData, _, refCon -> OSStatus in
                    guard let refCon else { return -1 }
                    let me = Unmanaged<AACEncoder>.fromOpaque(refCon)
                        .takeUnretainedValue()
                    return me.provideInput(ioPacketsPtr, ioData)
                },
                Unmanaged.passUnretained(self).toOpaque(),
                &ioPackets, ablPtr.unsafeMutablePointer, &packetDesc)
        }
        if status != noErr {
            onLog?("AAC 编码失败：OSStatus \(status)")
            return
        }
        let size = Int(packetDesc.mDataByteSize)
        guard ioPackets == 1, size > 0, size <= outBuf.count else { return }
        onFrame?(Data(outBuf.prefix(size)))
    }

    private func provideInput(
        _ ioPackets: UnsafeMutablePointer<UInt32>,
        _ ioData: UnsafeMutablePointer<AudioBufferList>
    ) -> OSStatus {
        let remaining = chunk.count - chunkOffset
        if remaining <= 0 {
            ioPackets.pointee = 0
            return noErr
        }
        let frames = min(Int(ioPackets.pointee), remaining / 4)
        let bytes = frames * 4
        chunk.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                ioData.pointee.mBuffers.mData =
                    UnsafeMutableRawPointer(mutating: base.advanced(by: chunkOffset))
            }
        }
        ioData.pointee.mBuffers.mNumberChannels = 2
        ioData.pointee.mBuffers.mDataByteSize = UInt32(bytes)
        ioPackets.pointee = UInt32(frames)
        chunkOffset += bytes
        return noErr
    }

    /// LPCM 样本（float/int16、交织/分声道、单/双声道）→ Int16 立体声交织
    private static func toStereoInt16(
        _ sampleBuffer: CMSampleBuffer,
        asbd: AudioStreamBasicDescription
    ) -> Data? {
        var ablSize = 0
        var blockBuffer: CMBlockBuffer?
        var status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: &ablSize,
            bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: 0, blockBufferOut: &blockBuffer)
        guard status == noErr, ablSize > 0 else { return nil }
        let ablPtr = UnsafeMutableRawPointer.allocate(
            byteCount: ablSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { ablPtr.deallocate() }
        status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr.assumingMemoryBound(to: AudioBufferList.self),
            bufferListSize: ablSize,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: 0, blockBufferOut: &blockBuffer)
        guard status == noErr else { return nil }
        let abl = UnsafeMutableAudioBufferListPointer(
            ablPtr.assumingMemoryBound(to: AudioBufferList.self))
        let channels = max(1, Int(asbd.mChannelsPerFrame))
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        // 关键：ReplayKit audioApp 是大端样本（flags 0xe），按小端读全是噪音。
        // 必须按 ASBD 的 IsBigEndian flag 动态换字节序，不能假设原生序。
        let bigEndian = asbd.mFormatFlags & kAudioFormatFlagIsBigEndian != 0
        let bits = Int(asbd.mBitsPerChannel)
        func sample(_ buf: AudioBuffer, _ index: Int) -> Int16 {
            guard let data = buf.mData else { return 0 }
            if isFloat, bits == 32 {
                var bits32 = data.assumingMemoryBound(to: UInt32.self)[index]
                if bigEndian { bits32 = bits32.byteSwapped }
                let v = Float(bitPattern: bits32)
                return Int16(max(-1, min(1, v)) * 32767)
            }
            if bits == 16 {
                let raw = data.assumingMemoryBound(to: UInt16.self)[index]
                return Int16(bitPattern: bigEndian ? raw.byteSwapped : raw)
            }
            if bits == 32 {
                var raw = data.assumingMemoryBound(to: UInt32.self)[index]
                if bigEndian { raw = raw.byteSwapped }
                return Int16(Int32(bitPattern: raw) >> 16)
            }
            if bits == 24 {
                let p = data.assumingMemoryBound(to: UInt8.self)
                let o = index * 3
                let v: Int32 = bigEndian
                    ? (Int32(p[o]) << 16) | (Int32(p[o + 1]) << 8) | Int32(p[o + 2])
                    : (Int32(p[o + 2]) << 16) | (Int32(p[o + 1]) << 8) | Int32(p[o])
                return Int16((v << 8) >> 16)
            }
            return 0
        }
        var out = Data()
        if abl.count >= 2 || (abl.count == 1 && channels == 1 && abl[0].mNumberChannels == 1) {
            // 分声道（或单声道单缓冲）
            let frames = Int(abl[0].mDataByteSize) / max(1, bits / 8)
            out.reserveCapacity(frames * 4)
            for i in 0..<frames {
                let l = sample(abl[0], i)
                let r = abl.count >= 2 ? sample(abl[1], i) : l
                withUnsafeBytes(of: l.littleEndian) { out.append(contentsOf: $0) }
                withUnsafeBytes(of: r.littleEndian) { out.append(contentsOf: $0) }
            }
        } else if abl.count == 1 {
            // 交织
            let frames = Int(abl[0].mDataByteSize) / max(1, (bits / 8) * channels)
            out.reserveCapacity(frames * 4)
            for i in 0..<frames {
                let l = sample(abl[0], i * channels)
                let r = channels >= 2 ? sample(abl[0], i * channels + 1) : l
                withUnsafeBytes(of: l.littleEndian) { out.append(contentsOf: $0) }
                withUnsafeBytes(of: r.littleEndian) { out.append(contentsOf: $0) }
            }
        }
        return out.isEmpty ? nil : out
    }
}
