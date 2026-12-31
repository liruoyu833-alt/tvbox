import SwiftUI
import UIKit
import WebKit
import Network
import AVFoundation
import Photos
import CoreMedia

// MARK: - 相册事件视频：涂鸦官方 RecordVideo 播放器（第三十九版 v5.7）
// v5.5 保存视频到相册：官方组件无导出 API，走播放时采集——画面原生
// takeSnapshot 定时截取画布区域存临时 JPEG，声音页面内 WebAudio PCM
// tap 采集，播完 AVAssetWriter 编码 H.264 MP4（采不到声音则无声版并
// 明示），存系统相册。播放兜底链与时序修复不变。
// v5.6 修编码卡死：v5.5 声音 CMSampleTimingInfo.duration 写成了整块
// 时长（该字段是每个采样的时长），434176 采样名义总时长约 309 分钟，
// 音画交织队列塞满后 isReadyForMoreMediaData 永假、无超时无限等。
// 本版改正每采样时长、音画按视频时长对齐（不足补静音/超出截断）、
// append 结果检查、就绪等待/总时长/finishWriting 全带超时、带声失败
// 自动降无声、生成显示真实帧进度、生成阶段取消真停（cancelWriting）。
// 官方 SDK（@ray-js/video-streams-sdk RecordVideo 子树，MIT）打包在
// RecordPlayer/ 离线资源里，WKWebView 嵌播放页。事件文件由原生先下载，
// 再经本机回环 HTTP 同源喂给播放页（绕开签名 COS 地址跨域），
// mediaKey 只在设备本地经 JS 桥传入，不进日志明文。

/// 本机回环 HTTP 服务：只绑 127.0.0.1、随机端口 + 随机令牌路径，关闭即停。
final class LoopbackPlayerServer {
    let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    var videoData = Data()
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "record-player-loopback")

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"), port: NWEndpoint.Port.any)
        let listener = try NWListener(using: params)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] conn in
            self?.handle(conn)
        }
        return try await withCheckedThrowingContinuation { cont in
            var resumed = false
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if !resumed {
                        resumed = true
                        cont.resume(returning: listener.port?.rawValue ?? 0)
                    }
                case .failed(let error):
                    if !resumed {
                        resumed = true
                        cont.resume(throwing: error)
                    }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) {
            [weak self] data, _, _, _ in
            guard let self else { conn.cancel(); return }
            let head = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            var body = Data()
            var type = "text/plain; charset=utf-8"
            var status = "200 OK"
            var extraHeaders = ""
            if path.contains("/\(token)/player.html") {
                body = Self.resource("player", "html") ?? Data()
                type = "text/html; charset=utf-8"
            } else if path.contains("/\(token)/record-bundle.js") {
                body = Self.resource("record-bundle", "js") ?? Data()
                type = "application/javascript; charset=utf-8"
            } else if path.contains("/\(token)/video") {
                body = videoData
                type = "application/octet-stream"
                // Range 支持：fetch/解码器若分段拉取也能拿到正确字节段
                if let range = Self.parseRange(head, total: body.count) {
                    let slice = body.subdata(in: range.lowerBound..<(range.upperBound + 1))
                    extraHeaders = "Content-Range: bytes \(range.lowerBound)-\(range.upperBound)/\(body.count)\r\n"
                    body = slice
                    status = "206 Partial Content"
                }
            } else {
                status = "404 Not Found"
            }
            if body.isEmpty, status == "200 OK" { status = "404 Not Found" }
            var response = Data(
                ("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\n"
                 + "Content-Length: \(body.count)\r\n\(extraHeaders)"
                 + "Accept-Ranges: bytes\r\n"
                 + "Access-Control-Allow-Origin: *\r\n"
                 + "Cross-Origin-Opener-Policy: same-origin\r\n"
                 + "Cross-Origin-Embedder-Policy: require-corp\r\n"
                 + "Cross-Origin-Resource-Policy: same-origin\r\n"
                 + "Connection: close\r\nCache-Control: no-store\r\n\r\n").utf8)
            response.append(body)
            conn.send(content: response, completion: .contentProcessed { _ in
                conn.cancel()
            })
        }
    }

    /// 解析 "Range: bytes=start-end"（含开放端），越界返回 nil 走整文件。
    private static func parseRange(_ head: String, total: Int) -> ClosedRange<Int>? {
        guard total > 0 else { return nil }
        for line in head.split(separator: "\r\n") {
            let lower = line.lowercased()
            guard lower.hasPrefix("range:") else { continue }
            let spec = lower.dropFirst("range:".count)
                .trimmingCharacters(in: .whitespaces)
            guard spec.hasPrefix("bytes=") else { return nil }
            let parts = spec.dropFirst("bytes=".count)
                .split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let start = Int(parts[0].trimmingCharacters(in: .whitespaces)),
                  start >= 0, start < total else { return nil }
            let endText = parts[1].trimmingCharacters(in: .whitespaces)
            let end = endText.isEmpty ? total - 1 : (Int(endText) ?? total - 1)
            return start...min(max(end, start), total - 1)
        }
        return nil
    }

    private static func resource(_ name: String, _ ext: String) -> Data? {
        guard let url = Bundle.main.url(
            forResource: name, withExtension: ext, subdirectory: "RecordPlayer")
        else { return nil }
        return try? Data(contentsOf: url)
    }
}

private struct ExportEncodeError: LocalizedError {
    let message: String
    var isCancelled = false
    var errorDescription: String? { message }
}

/// 编码在后台线程跑，取消标志需跨线程可见（生成阶段取消真停）。
private final class ExportCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func cancel() { lock.lock(); value = true; lock.unlock() }
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }; return value
    }
}

@MainActor
final class RecordPlayerModel: NSObject, ObservableObject,
                               WKScriptMessageHandler, WKNavigationDelegate {
    @Published var status = "unPlayed"
    @Published var currentSeconds: Double = 0
    @Published var durationSeconds: Double = 0
    @Published var angle: Int = 90
    @Published var exporting = false
    @Published var exportProgress: Double = 0
    @Published var exportText = ""
    var onDiag: ((String) -> Void)?
    /// 保存进度/结果回调：(提示文案, 是否仍在保存中)
    var onExportEvent: ((String, Bool) -> Void)?

    private enum ExportPhase { case idle, preparing, recording, finishing }
    private var exportPhase: ExportPhase = .idle
    private var pendingExport = false
    private var exportCancelled = false
    private var encodeCancelFlag = ExportCancelFlag()
    private var canvasRect: CGRect? = nil
    private var exportDir: URL? = nil
    nonisolated(unsafe) private var frameFiles: [(url: URL, pts: Double)] = []
    private var frameSeq = 0
    private var droppedFrames = 0
    nonisolated(unsafe) private var outputSize = CGSize.zero
    private var snapshotInFlight = false
    private var pendingFrameWrites = 0
    private let frameWriteQueue = DispatchQueue(label: "record-export-frames")
    private var captureTask: Task<Void, Never>? = nil
    private var recordingStart: CFTimeInterval = 0
    private var audioHandle: FileHandle? = nil
    private var audioURL: URL? = nil
    private var audioRate: Double = 0
    private var audioFirstOffset: Double = 0
    private var audioSamples = 0

    let webView: WKWebView
    private let server = LoopbackPlayerServer()
    private var mediaKey = ""
    private var loopbackBase = ""
    private var signedURL = ""
    private var pageLoaded = false
    private var started = false

    private let proxy = ScriptHandlerProxy()

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // handler 必须在创建 WKWebView 前注册（configuration 会被拷贝）
        config.userContentController.add(proxy, name: "player")
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        proxy.target = self
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.navigationDelegate = self
    }

    var statusText: String {
        switch status {
        case "unPlayed": return "加载中…"
        case "ready": return "就绪"
        case "playing": return "播放中"
        case "pause": return "已暂停"
        case "end": return "播放结束"
        case "fail": return "播放失败"
        default: return status
        }
    }

    func start(data: Data, signedURL: String, mediaKey: String, angle: Int) {
        guard !started else { return }
        started = true
        self.mediaKey = mediaKey
        self.signedURL = signedURL
        self.angle = ((angle % 360) + 360) % 360
        try? AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        server.videoData = data
        Task { @MainActor in
            do {
                let port = try await server.start()
                guard port != 0 else {
                    onDiag?("本机播放服务启动失败（端口为 0）")
                    status = "fail"
                    return
                }
                let base = "http://127.0.0.1:\(port)/\(server.token)"
                loopbackBase = base
                // 签名 query 只记参数名，不记值
                let queryKeys = URL(string: signedURL)
                    .flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                    .queryItems?.map(\.name).joined(separator: ",") ?? "无"
                onDiag?("同源喂文件：本机回环 HTTP（127.0.0.1，事件文件 \(data.count) 字节）；签名 query 参数名=\(queryKeys)")
                if let url = URL(string: "\(base)/player.html") {
                    webView.load(URLRequest(url: url))
                }
            } catch {
                onDiag?("本机播放服务启动失败：\(error.localizedDescription)")
                status = "fail"
            }
        }
    }

    func stop() {
        if exporting {
            encodeCancelFlag.cancel()
            cleanupExport()
            exporting = false
            exportPhase = .idle
            pendingExport = false
            onExportEvent?("已取消保存视频", false)
        }
        webView.evaluateJavaScript("window.__stop && window.__stop()")
        server.stop()
        started = false
        pageLoaded = false
    }

    func togglePlay() {
        guard !exporting else { return }
        if status == "playing" {
            webView.evaluateJavaScript("window.__pause && window.__pause()")
        } else if status == "fail" {
            // 全招失败后点播放：重跑兜底链
            status = "unPlayed"
            currentSeconds = 0
            durationSeconds = 0
            initPlayer()
        } else {
            webView.evaluateJavaScript("window.__play && window.__play()")
        }
    }

    func rotate() {
        guard !exporting else { return }
        angle = (angle + 90) % 360
        status = "unPlayed"
        currentSeconds = 0
        durationSeconds = 0
        onDiag?("旋转到 \(angle)° 重新初始化播放器")
        initPlayer()
    }

    private func initPlayer(prefixJS: String = "") {
        guard pageLoaded, !loopbackBase.isEmpty else { return }
        // 自动兜底链（JS 侧逐招试，playing 且时长/进度有值即锁定）：
        // 1 回环同源（文件已下载，不受 CORS/签名过期影响）
        // 2 官方签名地址直喂（官方 H5 预期用法）
        // 3 回环保留原始签名 query
        // 4 回环同源但宽高互换（防 deviceWidth/Height 预期相反）
        var attempts: [[String: Any]] = [[
            "name": "回环同源", "url": "\(loopbackBase)/video?sign=local",
            "deviceWidth": 864, "deviceHeight": 480, "angle": angle,
        ]]
        if !signedURL.isEmpty {
            attempts.append([
                "name": "官方签名直喂", "url": signedURL,
                "deviceWidth": 864, "deviceHeight": 480, "angle": angle,
            ])
            if let query = URL(string: signedURL)?.query, !query.isEmpty,
               query != "sign=local" {
                attempts.append([
                    "name": "回环原始query",
                    "url": "\(loopbackBase)/video?\(query)",
                    "deviceWidth": 864, "deviceHeight": 480, "angle": angle,
                ])
            }
        }
        attempts.append([
            "name": "回环宽高互换", "url": "\(loopbackBase)/video?sign=local",
            "deviceWidth": 480, "deviceHeight": 864, "angle": angle,
        ])
        let cfg: [String: Any] = [
            "attempts": attempts,
            "mediaKey": mediaKey,
            "canvasWidth": 360,
            "canvasHeight": 640,
        ]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: cfg),
              let json = String(data: jsonData, encoding: .utf8)
        else { return }
        webView.evaluateJavaScript("\(prefixJS)window.__init(\(json))") { [weak self] _, error in
            if let error {
                Task { @MainActor in
                    self?.onDiag?("初始化调用失败：\(error.localizedDescription)")
                    self?.status = "fail"
                }
            }
        }
    }

    // MARK: - 保存视频到相册（v5.5 播放采集 + v5.6 编码修复）

    func beginExport() {
        guard !exporting else { return }
        exporting = true
        exportCancelled = false
        encodeCancelFlag = ExportCancelFlag()
        exportProgress = 0
        exportText = "正在保存视频：准备中…"
        onExportEvent?("正在保存视频：从头播放并采集，播完自动存到相册", true)
        if pageLoaded, !loopbackBase.isEmpty {
            armAndRestartForExport()
        } else {
            // 播放页还没加载完（刚点保存先下载视频的情形），加载完再开始
            pendingExport = true
            exportPhase = .preparing
            onDiag?("保存已排队，等播放页加载")
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 35_000_000_000)
                guard let self, self.exporting, self.pendingExport
                else { return }
                self.failExport("保存失败：播放页 35 秒未加载，展开诊断详情截图发我。")
            }
        }
    }

    private func armAndRestartForExport() {
        setupExportTemp()
        exportPhase = .preparing
        status = "unPlayed"
        currentSeconds = 0
        onDiag?("保存开始：重新从头播放并采集画面/声音，angle=\(angle)")
        initPlayer(prefixJS: "window.__exportArm&&window.__exportArm();")
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 35_000_000_000)
            guard let self, self.exporting, self.exportPhase == .preparing
            else { return }
            self.failExport("保存失败：播放器 35 秒未开始播放，展开诊断详情截图发我。")
        }
    }

    private func setupExportTemp() {
        cleanupExportFilesOnly()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("record-export-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        exportDir = dir
        frameFiles = []
        frameSeq = 0
        droppedFrames = 0
        outputSize = .zero
        audioRate = 0
        audioFirstOffset = 0
        audioSamples = 0
        let audio = dir.appendingPathComponent("audio.pcm")
        FileManager.default.createFile(atPath: audio.path, contents: nil)
        audioURL = audio
        audioHandle = try? FileHandle(forWritingTo: audio)
    }

    private func cleanupExportFilesOnly() {
        try? audioHandle?.close()
        audioHandle = nil
        if let exportDir {
            try? FileManager.default.removeItem(at: exportDir)
        }
        exportDir = nil
        audioURL = nil
    }

    private func cleanupExport() {
        captureTask?.cancel()
        captureTask = nil
        cleanupExportFilesOnly()
        frameFiles = []
    }

    func cancelExport() {
        guard exporting else { return }
        if exportPhase == .finishing {
            exportCancelled = true
            encodeCancelFlag.cancel()
            exportText = "正在取消保存…"
            onDiag?("生成阶段取消已发出，编码线程将 cancelWriting 停下")
            return
        }
        webView.evaluateJavaScript(
            "window.__exportCancel&&window.__exportCancel();"
            + "window.__pause&&window.__pause()")
        cleanupExport()
        exporting = false
        exportPhase = .idle
        pendingExport = false
        if status == "playing" { status = "pause" }
        onDiag?("保存已取消，临时文件已删")
        onExportEvent?("已取消保存视频", false)
    }

    private func failExport(_ message: String) {
        guard exporting else { return }
        webView.evaluateJavaScript("window.__exportCancel&&window.__exportCancel()")
        cleanupExport()
        exporting = false
        exportPhase = .idle
        pendingExport = false
        onDiag?(message)
        onExportEvent?(message, false)
    }

    /// 换招时 JS 发 exportReset：清掉已采集帧/声音，回到准备阶段等下一招。
    private func resetExportCapture() {
        guard exporting, exportPhase == .recording || exportPhase == .preparing
        else { return }
        captureTask?.cancel()
        captureTask = nil
        frameWriteQueue.sync {}
        for frame in frameFiles {
            try? FileManager.default.removeItem(at: frame.url)
        }
        frameFiles = []
        frameSeq = 0
        try? audioHandle?.close()
        if let audioURL {
            try? FileManager.default.removeItem(at: audioURL)
            FileManager.default.createFile(atPath: audioURL.path, contents: nil)
            audioHandle = try? FileHandle(forWritingTo: audioURL)
        }
        audioRate = 0
        audioSamples = 0
        exportPhase = .preparing
        exportProgress = 0
        onDiag?("保存采集已重置，等下一招播放")
    }

    private func startRecordingCapture() {
        guard exporting, exportPhase == .preparing else { return }
        exportPhase = .recording
        recordingStart = CACurrentMediaTime()
        exportText = "正在保存视频：采集中…"
        onDiag?("保存画面采集开始（目标约 15fps，画布区域 "
            + "\(canvasRect.map { "\(Int($0.width))×\(Int($0.height))pt" } ?? "整页")）")
        captureTask?.cancel()
        captureTask = Task { @MainActor [weak self] in
            while let self, self.exporting, self.exportPhase == .recording,
                  !Task.isCancelled {
                self.captureFrame()
                try? await Task.sleep(nanoseconds: 66_000_000)
                let elapsed = CACurrentMediaTime() - self.recordingStart
                let limit = max(60, self.durationSeconds + 20)
                if elapsed > limit {
                    self.onDiag?("保存采集超时（\(Int(elapsed)) 秒），按已采集部分生成")
                    self.finishExport()
                    break
                }
            }
        }
    }

    private func captureFrame() {
        guard exportPhase == .recording, let exportDir else { return }
        guard !snapshotInFlight, pendingFrameWrites < 4 else {
            droppedFrames += 1
            return
        }
        var rect = canvasRect ?? webView.bounds
        rect = rect.insetBy(dx: 1, dy: 1).intersection(webView.bounds)
        guard rect.width > 10, rect.height > 10 else { return }
        let config = WKSnapshotConfiguration()
        config.rect = rect
        let pts = CACurrentMediaTime() - recordingStart
        frameSeq += 1
        let seq = frameSeq
        snapshotInFlight = true
        webView.takeSnapshot(with: config) { [weak self] image, _ in
            Task { @MainActor in
                guard let self else { return }
                self.snapshotInFlight = false
                guard self.exporting, self.exportPhase == .recording,
                      let image else {
                    self.droppedFrames += 1
                    return
                }
                self.pendingFrameWrites += 1
                let file = exportDir.appendingPathComponent(
                    String(format: "frame_%04d.jpg", seq))
                self.frameWriteQueue.async { [weak self] in
                    guard let self else { return }
                    if self.outputSize == .zero {
                        self.outputSize = Self.exportOutputSize(for: image.size)
                    }
                    let target = self.outputSize
                    var out = image
                    if image.size != target {
                        let format = UIGraphicsImageRendererFormat()
                        format.scale = 1
                        format.opaque = true
                        out = UIGraphicsImageRenderer(size: target, format: format)
                            .image { _ in
                                image.draw(in: CGRect(origin: .zero, size: target))
                            }
                    }
                    if let jpeg = out.jpegData(compressionQuality: 0.82) {
                        try? jpeg.write(to: file)
                        self.frameFiles.append((url: file, pts: pts))
                    }
                    DispatchQueue.main.async { self.pendingFrameWrites -= 1 }
                }
            }
        }
    }

    private nonisolated static func exportOutputSize(for size: CGSize) -> CGSize {
        let longest = max(size.width, size.height)
        let scale = longest > 864 ? 864 / longest : 1
        func even(_ v: CGFloat) -> CGFloat {
            max(2, (v * scale / 2).rounded() * 2)
        }
        return CGSize(width: even(size.width), height: even(size.height))
    }

    private func appendAudio(_ dict: [String: Any]) {
        guard exporting, let b64 = dict["b64"] as? String,
              let data = Data(base64Encoded: b64) else { return }
        let rate = (dict["rate"] as? NSNumber)?.doubleValue ?? 0
        let samples = (dict["samples"] as? NSNumber)?.intValue ?? (data.count / 2)
        if audioSamples == 0 {
            audioRate = rate
            audioFirstOffset = ((dict["offsetMs"] as? NSNumber)?.doubleValue ?? 0) / 1000
        }
        audioHandle?.write(data)
        audioSamples += samples
    }

    private func finishExport() {
        guard exporting, exportPhase == .recording else { return }
        exportPhase = .finishing
        captureTask?.cancel()
        captureTask = nil
        exportProgress = 0
        exportText = "正在生成视频…"
        onExportEvent?("正在生成视频…", true)
        // 让页面把最后一截声音发回来
        webView.evaluateJavaScript("window.__exportFinish&&window.__exportFinish()")
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, self.exporting else { return }
            self.frameWriteQueue.sync {}
            try? self.audioHandle?.close()
            self.audioHandle = nil
            let frames = self.frameFiles.sorted { $0.pts < $1.pts }
            let size = self.outputSize
            let audioURL = self.audioURL
            let rate = self.audioRate
            let offset = self.audioFirstOffset
            let samples = self.audioSamples
            let dropped = self.droppedFrames
            let dir = self.exportDir
            guard frames.count >= 5, size.width > 0, let dir else {
                self.failExport("保存失败：只采集到 \(frames.count) 帧画面，展开诊断详情截图发我。")
                return
            }
            let wantAudio = samples > 0 && rate > 0
                && Double(samples) / rate > 0.5
            self.onDiag?("保存采集完成：\(frames.count) 帧（丢 \(dropped) 帧），"
                + "输出 \(Int(size.width))×\(Int(size.height))，声音 "
                + (wantAudio
                   ? "\(samples) 采样 @\(Int(rate))Hz"
                   : "未采集到，按无声生成"))
            do {
                let outURL = dir.appendingPathComponent("event.mp4")
                let cancelFlag = self.encodeCancelFlag
                let diagHandler = self.onDiag
                // 编码在后台线程，进度/诊断回主线程刷新界面（真实帧进度）
                let onProgress: (Int, Int) -> Void = { [weak self] done, total in
                    Task { @MainActor in
                        guard let self, self.exporting,
                              self.exportPhase == .finishing else { return }
                        self.exportProgress = total > 0
                            ? Double(done) / Double(total) : 0
                        self.exportText = "正在生成视频… \(done)/\(total) 帧"
                    }
                }
                let onEncodeDiag: (String) -> Void = { line in
                    Task { @MainActor in diagHandler?(line) }
                }
                // encodeMP4 内部带声失败自动降无声并返回是否有声音
                func runEncode(withAudio: Bool) async throws -> Bool {
                    try? FileManager.default.removeItem(at: outURL)
                    return try await Task.detached(priority: .userInitiated) {
                        try Self.encodeMP4(
                            frames: frames, size: size,
                            audioURL: withAudio ? audioURL : nil,
                            audioRate: withAudio ? rate : 0,
                            audioOffset: withAudio ? offset : 0,
                            output: outURL, cancelFlag: cancelFlag,
                            onProgress: onProgress, onDiag: onEncodeDiag)
                    }.value
                }
                let hasAudio = try await runEncode(
                    withAudio: wantAudio && audioURL != nil)
                let fileBytes = ((try? FileManager.default.attributesOfItem(
                    atPath: outURL.path))?[.size] as? NSNumber)?.intValue ?? 0
                self.onDiag?("生成完成：event.mp4 \(fileBytes) 字节，"
                    + (hasAudio ? "有声音" : "无声音") + "，开始存相册")
                if self.exportCancelled {
                    self.cleanupExport()
                    self.exporting = false
                    self.exportPhase = .idle
                    self.onDiag?("保存已取消，生成的视频已删")
                    self.onExportEvent?("已取消保存视频", false)
                    return
                }
                let saved = await Self.saveVideoToPhotos(outURL)
                let seconds = (frames.last?.pts ?? 0) - (frames.first?.pts ?? 0)
                self.onDiag?("存相册结果：\(saved ? "成功" : "失败")")
                self.cleanupExport()
                self.exporting = false
                self.exportPhase = .idle
                if saved {
                    let msg = "视频已保存到相册（\(Int(seconds.rounded())) 秒，"
                        + "\(Int(size.width))×\(Int(size.height))，"
                        + (hasAudio ? "有声音" : "无声音") + "）"
                    self.onDiag?(msg)
                    self.onExportEvent?(msg, false)
                } else {
                    let msg = "保存失败：相册权限没开或写入失败，去系统设置里允许后重试。"
                    self.onDiag?(msg)
                    self.onExportEvent?(msg, false)
                }
            } catch let error as ExportEncodeError where error.isCancelled {
                self.cleanupExport()
                self.exporting = false
                self.exportPhase = .idle
                self.onDiag?("生成阶段已取消，临时文件已删")
                self.onExportEvent?("已取消保存视频", false)
            } catch {
                self.failExport("保存失败：生成视频出错（\(error.localizedDescription)），展开诊断详情截图发我。")
            }
        }
    }

    private static func saveVideoToPhotos(_ url: URL) async -> Bool {
        let status = await withCheckedContinuation { cont in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { cont.resume(returning: $0) }
        }
        guard status == .authorized || status == .limited else { return false }
        return await withCheckedContinuation { cont in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }) { ok, _ in cont.resume(returning: ok) }
        }
    }

    // MARK: 离线编码（采集帧 JPEG + PCM 声音 -> H.264/AAC MP4）

    // v5.7 修保存倒置+无声：①截帧 JPEG 本身正向，旧版喂帧时对
    // CGContext 又做了一次 translate+scale(1,-1) 垂直翻转，而位图
    // 上下文内存首行即画面顶部、正常 draw 已正向，多翻一次就上下
    // 颠倒——本版像素直写不翻转。②带声改分开编码再合成：先无声
    // 编码视频（v5.6 已真机证实通）、单独编码 AAC 音频，再
    // AVMutableComposition 合成导出，避开音画交织喂入时视频输入
    // 长时间不就绪；音频/合成任一步失败自动用已编码画面降无声。
    // 返回是否带声音。
    private nonisolated static func encodeMP4(
        frames: [(url: URL, pts: Double)], size: CGSize,
        audioURL: URL?, audioRate: Double, audioOffset: Double,
        output: URL, cancelFlag: ExportCancelFlag,
        onProgress: ((Int, Int) -> Void)? = nil,
        onDiag: ((String) -> Void)? = nil) throws -> Bool {
        // 时间戳归一：首帧为 0，单调递增；视频时长为准对齐声音
        let basePTS = frames.first?.pts ?? 0
        var normFrames: [(url: URL, pts: Double)] = []
        var lastNorm = -1.0
        for frame in frames {
            let pts = max(frame.pts - basePTS, lastNorm + 1.0 / 30.0)
            lastNorm = pts
            normFrames.append((url: frame.url, pts: pts))
        }
        let videoDuration = (normFrames.last?.pts ?? 0) + 0.1
        var audioChunks: [(data: Data, pts: Double, samples: Int)] = []
        if let audioURL, audioRate > 0,
           let pcm = try? Data(contentsOf: audioURL), pcm.count >= 2048 {
            // 对齐：偏移钳到 [0, 视频时长]，超出截断、不足补静音
            let startOffset = min(max(audioOffset, 0), videoDuration)
            let maxSamples = max(0, Int((videoDuration - startOffset) * audioRate))
            let totalSamples = min(pcm.count / 2, maxSamples)
            let chunkSamples = 2048
            var sampleIndex = 0
            while sampleIndex < totalSamples {
                let count = min(chunkSamples, totalSamples - sampleIndex)
                audioChunks.append((
                    data: pcm.subdata(
                        in: (sampleIndex * 2)..<((sampleIndex + count) * 2)),
                    pts: startOffset + Double(sampleIndex) / audioRate,
                    samples: count))
                sampleIndex += count
            }
            var padIndex = totalSamples
            while padIndex < maxSamples {
                let count = min(chunkSamples, maxSamples - padIndex)
                audioChunks.append((
                    data: Data(count: count * 2),
                    pts: startOffset + Double(padIndex) / audioRate,
                    samples: count))
                padIndex += count
            }
            onDiag?("声音对齐：原始 \(pcm.count / 2) 采样，"
                + "截断/补静音后 \(maxSamples) 采样"
                + "（\(String(format: "%.2f", Double(maxSamples) / audioRate)) 秒），"
                + "共 \(audioChunks.count) 块")
        }
        let wantAudio = !audioChunks.isEmpty
        onDiag?("编码开始：\(normFrames.count) 帧 \(Int(size.width))×\(Int(size.height))，"
            + "视频时长 \(String(format: "%.2f", videoDuration)) 秒，"
            + (wantAudio
               ? "声音偏移 \(String(format: "%.2f", max(0, audioOffset))) 秒 @\(Int(audioRate))Hz，分开编码再合成"
               : "无声")
            + "；画面方向：像素直写不翻转（修倒置）")

        guard wantAudio else {
            try encodeVideoOnly(
                frames: normFrames, size: size, output: output,
                cancelFlag: cancelFlag, onProgress: onProgress, onDiag: onDiag)
            onDiag?("编码完成：文件 \(fileBytes(output)) 字节，无声音")
            return false
        }

        let dir = output.deletingLastPathComponent()
        let videoTemp = dir.appendingPathComponent("event-video.mp4")
        let audioTemp = dir.appendingPathComponent("event-audio.m4a")
        defer {
            try? FileManager.default.removeItem(at: videoTemp)
            try? FileManager.default.removeItem(at: audioTemp)
        }
        try? FileManager.default.removeItem(at: videoTemp)
        try? FileManager.default.removeItem(at: audioTemp)
        // 第一步：无声编码视频（单输入，v5.6 已真机证实通）
        try encodeVideoOnly(
            frames: normFrames, size: size, output: videoTemp,
            cancelFlag: cancelFlag, onProgress: onProgress, onDiag: onDiag)
        do {
            // 第二步：单独编码 AAC 音频；第三步：合成导出
            try encodeAudioOnly(
                chunks: audioChunks, rate: audioRate, output: audioTemp,
                cancelFlag: cancelFlag, onDiag: onDiag)
            try muxVideoAudio(
                video: videoTemp, audio: audioTemp, output: output,
                cancelFlag: cancelFlag, onDiag: onDiag)
            onDiag?("编码完成：文件 \(fileBytes(output)) 字节，有声音")
            return true
        } catch let error as ExportEncodeError where error.isCancelled {
            throw error
        } catch {
            onDiag?("带声音编码失败（\(error.localizedDescription)），"
                + "自动改无声（用已编码画面）")
            try? FileManager.default.removeItem(at: output)
            try FileManager.default.moveItem(at: videoTemp, to: output)
            onDiag?("编码完成：文件 \(fileBytes(output)) 字节，无声音")
            return false
        }
    }

    private nonisolated static func fileBytes(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(
            atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    private nonisolated static func encodeWriterState(
        _ writer: AVAssetWriter) -> String {
        switch writer.status {
        case .writing: return "writing"
        case .completed: return "completed"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        case .unknown: return "unknown"
        @unknown default: return "other"
        }
    }

    private nonisolated static func encodeCheckAlive(
        writer: AVAssetWriter, deadline: Date,
        cancelFlag: ExportCancelFlag) throws {
        if cancelFlag.isCancelled {
            writer.cancelWriting()
            throw ExportEncodeError(message: "已取消", isCancelled: true)
        }
        if writer.status == .failed {
            throw ExportEncodeError(
                message: writer.error?.localizedDescription ?? "编码失败")
        }
        if Date() > deadline {
            writer.cancelWriting()
            throw ExportEncodeError(message: "生成超时（60 秒），已停止")
        }
    }

    private nonisolated static func encodeFinish(
        writer: AVAssetWriter, output: URL) throws {
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        if semaphore.wait(timeout: .now() + 15) == .timedOut {
            writer.cancelWriting()
            throw ExportEncodeError(message: "编码收尾超时（15 秒），已停止")
        }
        guard writer.status == .completed else {
            throw ExportEncodeError(
                message: writer.error?.localizedDescription ?? "编码收尾失败")
        }
        guard fileBytes(output) > 0 else {
            throw ExportEncodeError(message: "生成文件为空")
        }
    }

    private nonisolated static func encodeVideoOnly(
        frames: [(url: URL, pts: Double)], size: CGSize,
        output: URL, cancelFlag: ExportCancelFlag,
        onProgress: ((Int, Int) -> Void)? = nil,
        onDiag: ((String) -> Void)? = nil) throws {
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(size.width),
                AVVideoHeightKey: Int(size.height),
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 1_500_000,
                    AVVideoMaxKeyFrameIntervalKey: 30,
                ],
            ])
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String:
                    kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
            ])
        guard writer.canAdd(videoInput) else {
            throw ExportEncodeError(message: "视频编码器不可用")
        }
        writer.add(videoInput)
        guard writer.startWriting() else {
            throw ExportEncodeError(
                message: writer.error?.localizedDescription ?? "编码启动失败")
        }
        writer.startSession(atSourceTime: .zero)
        let deadline = Date().addingTimeInterval(60)
        var skippedFrames = 0
        onProgress?(0, frames.count)
        for (index, frame) in frames.enumerated() {
            // 就绪等待带超时：5 秒不就绪即判卡死抛错
            var stallSince: Date? = nil
            while !videoInput.isReadyForMoreMediaData {
                try encodeCheckAlive(
                    writer: writer, deadline: deadline, cancelFlag: cancelFlag)
                if stallSince == nil {
                    stallSince = Date()
                } else if Date().timeIntervalSince(stallSince!) > 5 {
                    writer.cancelWriting()
                    throw ExportEncodeError(
                        message: "画面编码等待超时（视频输入 5 秒未就绪，"
                            + "已喂 \(index)/\(frames.count) 帧，"
                            + "writer=\(encodeWriterState(writer))）")
                }
                Thread.sleep(forTimeInterval: 0.005)
            }
            try encodeCheckAlive(
                writer: writer, deadline: deadline, cancelFlag: cancelFlag)
            onProgress?(index + 1, frames.count)
            if (index + 1) % 30 == 0 || index + 1 == frames.count {
                onDiag?("编码进度：画面 \(index + 1)/\(frames.count) 帧，"
                    + "writer=\(encodeWriterState(writer))")
            }
            guard let image = UIImage(contentsOfFile: frame.url.path),
                  let cgImage = image.cgImage,
                  let pool = adaptor.pixelBufferPool
            else {
                skippedFrames += 1
                continue
            }
            var pixelBuffer: CVPixelBuffer? = nil
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
            guard let buffer = pixelBuffer else {
                skippedFrames += 1
                continue
            }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer),
                width: Int(size.width), height: Int(size.height),
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue) {
                // 不做垂直翻转：位图内存首行即画面顶部，正常 draw
                // 已正向；旧版多翻一次导致保存画面上下颠倒。
                context.draw(cgImage, in: CGRect(origin: .zero, size: size))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            let appended = adaptor.append(
                buffer,
                withPresentationTime: CMTime(
                    seconds: frame.pts, preferredTimescale: 600))
            if !appended {
                throw ExportEncodeError(
                    message: "画面帧写入失败（第 \(index + 1) 帧，"
                        + "writer=\(encodeWriterState(writer))"
                        + (writer.error.map { "，\($0.localizedDescription)" } ?? "")
                        + "）")
            }
        }
        if skippedFrames > 0 {
            onDiag?("编码跳过 \(skippedFrames) 帧无法解码的画面")
        }
        try encodeCheckAlive(
            writer: writer, deadline: deadline, cancelFlag: cancelFlag)
        videoInput.markAsFinished()
        try encodeFinish(writer: writer, output: output)
        onDiag?("画面编码完成：\(frames.count) 帧，文件 \(fileBytes(output)) 字节")
    }

    private nonisolated static func encodeAudioOnly(
        chunks: [(data: Data, pts: Double, samples: Int)],
        rate: Double, output: URL, cancelFlag: ExportCancelFlag,
        onDiag: ((String) -> Void)? = nil) throws {
        let writer = try AVAssetWriter(outputURL: output, fileType: .m4a)
        let audioInput = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
            ],
            sourceFormatHint: makeAudioFormatDescription(rate: rate))
        audioInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(audioInput) else {
            throw ExportEncodeError(message: "声音编码器不可用")
        }
        writer.add(audioInput)
        guard writer.startWriting() else {
            throw ExportEncodeError(
                message: writer.error?.localizedDescription ?? "声音编码启动失败")
        }
        writer.startSession(atSourceTime: .zero)
        onDiag?("声音单独编码开始：\(chunks.count) 块 AAC 单声道 @\(Int(rate))Hz")
        let deadline = Date().addingTimeInterval(60)
        for (index, chunk) in chunks.enumerated() {
            var stallSince: Date? = nil
            while !audioInput.isReadyForMoreMediaData {
                try encodeCheckAlive(
                    writer: writer, deadline: deadline, cancelFlag: cancelFlag)
                if stallSince == nil {
                    stallSince = Date()
                } else if Date().timeIntervalSince(stallSince!) > 5 {
                    writer.cancelWriting()
                    throw ExportEncodeError(
                        message: "声音编码等待超时（声音输入 5 秒未就绪，"
                            + "已喂 \(index)/\(chunks.count) 块，"
                            + "writer=\(encodeWriterState(writer))）")
                }
                Thread.sleep(forTimeInterval: 0.005)
            }
            try encodeCheckAlive(
                writer: writer, deadline: deadline, cancelFlag: cancelFlag)
            guard let sample = makeAudioSampleBuffer(
                data: chunk.data, rate: rate,
                pts: chunk.pts, samples: chunk.samples) else {
                throw ExportEncodeError(message: "声音采样缓冲创建失败")
            }
            if !audioInput.append(sample) {
                throw ExportEncodeError(
                    message: "声音块写入失败（第 \(index + 1) 块，"
                        + "writer=\(encodeWriterState(writer))"
                        + (writer.error.map { "，\($0.localizedDescription)" } ?? "")
                        + "）")
            }
        }
        try encodeCheckAlive(
            writer: writer, deadline: deadline, cancelFlag: cancelFlag)
        audioInput.markAsFinished()
        try encodeFinish(writer: writer, output: output)
        onDiag?("声音编码完成：\(chunks.count) 块，文件 \(fileBytes(output)) 字节")
    }

    private nonisolated static func muxVideoAudio(
        video: URL, audio: URL, output: URL,
        cancelFlag: ExportCancelFlag,
        onDiag: ((String) -> Void)? = nil) throws {
        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: audio)
        guard let videoSource = videoAsset.tracks(withMediaType: .video).first,
              let audioSource = audioAsset.tracks(withMediaType: .audio).first
        else {
            throw ExportEncodeError(message: "合成失败：音视频轨缺失")
        }
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid),
              let audioTrack = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid)
        else {
            throw ExportEncodeError(message: "合成失败：无法建轨")
        }
        let videoDuration = videoAsset.duration
        try videoTrack.insertTimeRange(
            CMTimeRange(start: .zero, duration: videoDuration),
            of: videoSource, at: .zero)
        videoTrack.preferredTransform = videoSource.preferredTransform
        let audioDuration = CMTimeMinimum(audioAsset.duration, videoDuration)
        try audioTrack.insertTimeRange(
            CMTimeRange(start: .zero, duration: audioDuration),
            of: audioSource, at: .zero)
        let presets = AVAssetExportSession.exportPresets(
            compatibleWith: composition)
        let preset = presets.contains(AVAssetExportPresetPassthrough)
            ? AVAssetExportPresetPassthrough
            : AVAssetExportPresetHighestQuality
        onDiag?("音画合成导出开始：preset="
            + (preset == AVAssetExportPresetPassthrough
               ? "passthrough" : "highestQuality"))
        guard let export = AVAssetExportSession(
            asset: composition, presetName: preset) else {
            throw ExportEncodeError(message: "合成失败：导出会话不可用")
        }
        try? FileManager.default.removeItem(at: output)
        export.outputURL = output
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = false
        let semaphore = DispatchSemaphore(value: 0)
        export.exportAsynchronously { semaphore.signal() }
        let deadline = Date().addingTimeInterval(30)
        while semaphore.wait(timeout: .now() + 0.2) == .timedOut {
            if cancelFlag.isCancelled {
                export.cancelExport()
                throw ExportEncodeError(message: "已取消", isCancelled: true)
            }
            if Date() > deadline {
                export.cancelExport()
                throw ExportEncodeError(message: "合成导出超时（30 秒），已停止")
            }
        }
        guard export.status == .completed else {
            throw ExportEncodeError(
                message: export.error?.localizedDescription ?? "合成导出失败")
        }
        guard fileBytes(output) > 0 else {
            throw ExportEncodeError(message: "合成文件为空")
        }
        onDiag?("音画合成完成：文件 \(fileBytes(output)) 字节")
    }
    private nonisolated static func makeAudioFormatDescription(
        rate: Double) -> CMAudioFormatDescription? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: rate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger
                | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0)
        var format: CMAudioFormatDescription? = nil
        guard CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &asbd,
            layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil,
            extensions: nil, formatDescriptionOut: &format) == noErr
        else { return nil }
        return format
    }

    private nonisolated static func makeAudioSampleBuffer(
        data: Data, rate: Double, pts: Double, samples: Int
    ) -> CMSampleBuffer? {
        guard let format = makeAudioFormatDescription(rate: rate)
        else { return nil }
        guard let memory = malloc(data.count) else { return nil }
        data.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                memcpy(memory, base, data.count)
            }
        }
        var block: CMBlockBuffer? = nil
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: memory, blockLength: data.count,
            blockAllocator: kCFAllocatorMalloc,
            customBlockSource: nil, offsetToData: 0,
            dataLength: data.count, flags: 0,
            blockBufferOut: &block) == noErr, let block
        else {
            free(memory)
            return nil
        }
        // duration 是每个采样的时长（1/采样率），v5.5 写成整块时长
        // 导致声音名义时长膨胀 2048 倍、交织队列塞满卡死。
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1,
                             timescale: Int32(max(1, rate.rounded()))),
            presentationTimeStamp: CMTime(seconds: pts,
                                          preferredTimescale: 600),
            decodeTimeStamp: .invalid)
        var sampleSize = 2
        var sampleBuffer: CMSampleBuffer? = nil
        guard CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: block, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil,
            formatDescription: format, sampleCount: samples,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer) == noErr
        else { return nil }
        return sampleBuffer
    }

    // MARK: WKNavigationDelegate / WKScriptMessageHandler

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            pageLoaded = true
            if pendingExport {
                pendingExport = false
                armAndRestartForExport()
            } else {
                initPlayer()
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView,
                             didFail navigation: WKNavigation!,
                             withError error: Error) {
        Task { @MainActor in
            onDiag?("播放页加载失败：\(error.localizedDescription)")
            status = "fail"
        }
    }

    nonisolated func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        let value = body["value"]
        Task { @MainActor in
            switch type {
            case "status":
                status = (value as? String) ?? status
                onDiag?("播放器状态：\(status)")
                if exporting {
                    if status == "playing" {
                        startRecordingCapture()
                    } else if status == "end" {
                        if exportPhase == .recording {
                            finishExport()
                        } else if exportPhase == .preparing {
                            failExport("保存失败：视频没开始播放就结束了，展开诊断详情截图发我。")
                        }
                    } else if status == "fail" {
                        failExport("保存失败：播放失败，展开诊断详情截图发我。")
                    }
                }
            case "durations":
                let raw = (value as? NSNumber)?.doubleValue ?? 0
                durationSeconds = raw > 1000 ? raw / 1000 : raw
            case "currentDuration":
                let raw = (value as? NSNumber)?.doubleValue ?? 0
                currentSeconds = raw / 1000
                if exporting, exportPhase == .recording {
                    exportProgress = durationSeconds > 0
                        ? min(currentSeconds / durationSeconds, 1) : 0
                    exportText = "正在保存视频… "
                        + "\(RecordPlayerView.timeText(currentSeconds))/"
                        + "\(RecordPlayerView.timeText(durationSeconds))"
                }
            case "canvasSize":
                break
            case "canvasRect":
                if let dict = value as? [String: Any] {
                    let x = (dict["x"] as? NSNumber)?.doubleValue ?? 0
                    let y = (dict["y"] as? NSNumber)?.doubleValue ?? 0
                    let w = (dict["w"] as? NSNumber)?.doubleValue ?? 0
                    let h = (dict["h"] as? NSNumber)?.doubleValue ?? 0
                    if w > 10, h > 10 {
                        canvasRect = CGRect(x: x, y: y, width: w, height: h)
                    }
                }
            case "exportStarted":
                startRecordingCapture()
            case "exportReset":
                resetExportCapture()
            case "audio":
                if let dict = value as? [String: Any] { appendAudio(dict) }
            case "audioDone":
                break
            case "error":
                status = "fail"
                onDiag?((value as? String) ?? "播放器错误")
                if exporting {
                    failExport("保存失败：播放失败，展开诊断详情截图发我。")
                }
            case "log":
                onDiag?((value as? String) ?? "")
            default:
                break
            }
        }
    }
}

/// 弱引用转发，避免 WKUserContentController 强引用 model 造成循环。
final class ScriptHandlerProxy: NSObject, WKScriptMessageHandler {
    weak var target: RecordPlayerModel?
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

struct RecordPlayerView: View {
    let data: Data
    let signedURL: String
    let mediaKey: String
    let initialAngle: Int
    var exportToken: Int = 0
    var autoExport: Bool = false
    var onDiag: (String) -> Void
    var onExportEvent: (String, Bool) -> Void = { _, _ in }
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = RecordPlayerModel()

    var body: some View {
        VStack(spacing: 10) {
            RecordWebView(webView: model.webView)
                .aspectRatio(9.0 / 16.0, contentMode: .fit)
                .frame(maxWidth: 360)
                .frame(maxWidth: .infinity)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            HStack(spacing: 14) {
                Button {
                    model.togglePlay()
                } label: {
                    Image(systemName: model.status == "playing"
                          ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title2)
                }
                .disabled(model.status == "unPlayed" || model.exporting)
                VStack(alignment: .leading, spacing: 3) {
                    ProgressView(
                        value: model.durationSeconds > 0
                            ? min(model.currentSeconds / model.durationSeconds, 1) : 0)
                    Text("\(Self.timeText(model.currentSeconds)) / \(Self.timeText(model.durationSeconds)) · \(model.statusText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    model.rotate()
                } label: {
                    Image(systemName: "rotate.right")
                        .font(.title3)
                }
                .disabled(model.exporting)
            }
            .padding(.horizontal, 4)
            if model.exporting {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        ProgressView(value: model.exportProgress)
                        Text(model.exportText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button("取消保存") { model.cancelExport() }
                        .buttonStyle(.bordered)
                }
                .padding(.horizontal, 4)
            }
        }
        .onAppear {
            model.onDiag = onDiag
            model.onExportEvent = onExportEvent
            model.start(data: data, signedURL: signedURL,
                        mediaKey: mediaKey, angle: initialAngle)
            if autoExport { model.beginExport() }
        }
        .onChange(of: exportToken) { _, newValue in
            if newValue > 0 { model.beginExport() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, model.exporting {
                model.cancelExport()
            }
        }
        .onDisappear { model.stop() }
    }

    static func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}

private struct RecordWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
