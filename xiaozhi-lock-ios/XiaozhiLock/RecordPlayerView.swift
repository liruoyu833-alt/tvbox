import SwiftUI
import UIKit
import WebKit
import Network
import AVFoundation

// MARK: - 相册事件视频：涂鸦官方 RecordVideo 播放器（第三十六版 v5.4）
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

@MainActor
final class RecordPlayerModel: NSObject, ObservableObject,
                               WKScriptMessageHandler, WKNavigationDelegate {
    @Published var status = "unPlayed"
    @Published var currentSeconds: Double = 0
    @Published var durationSeconds: Double = 0
    @Published var angle: Int = 90
    var onDiag: ((String) -> Void)?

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
        webView.evaluateJavaScript("window.__stop && window.__stop()")
        server.stop()
        started = false
        pageLoaded = false
    }

    func togglePlay() {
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
        angle = (angle + 90) % 360
        status = "unPlayed"
        currentSeconds = 0
        durationSeconds = 0
        onDiag?("旋转到 \(angle)° 重新初始化播放器")
        initPlayer()
    }

    private func initPlayer() {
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
        webView.evaluateJavaScript("window.__init(\(json))") { [weak self] _, error in
            if let error {
                Task { @MainActor in
                    self?.onDiag?("初始化调用失败：\(error.localizedDescription)")
                    self?.status = "fail"
                }
            }
        }
    }

    // MARK: WKNavigationDelegate / WKScriptMessageHandler

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            pageLoaded = true
            initPlayer()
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
            case "durations":
                let raw = (value as? NSNumber)?.doubleValue ?? 0
                durationSeconds = raw > 1000 ? raw / 1000 : raw
            case "currentDuration":
                let raw = (value as? NSNumber)?.doubleValue ?? 0
                currentSeconds = raw / 1000
            case "canvasSize":
                break
            case "error":
                status = "fail"
                onDiag?((value as? String) ?? "播放器错误")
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
    var onDiag: (String) -> Void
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
                .disabled(model.status == "unPlayed")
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
            }
            .padding(.horizontal, 4)
        }
        .onAppear {
            model.onDiag = onDiag
            model.start(data: data, signedURL: signedURL,
                        mediaKey: mediaKey, angle: initialAngle)
        }
        .onDisappear { model.stop() }
    }

    private static func timeText(_ seconds: Double) -> String {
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
