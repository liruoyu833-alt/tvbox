import Foundation
import Network
import CommonCrypto

/// 第四版猫眼播放：本地 HTTP 服务托管解密后的 HLS。
///
/// 已证实（第三版实测）：key URI 自带 query、密钥原样可拉 16 字节、分片 AES 解密后
/// TS 同步正常（H.264+AAC），密钥/签名不是病根；第三版 AVAssetResourceLoader 自定义
/// scheme 代理反而报 -12881 custom url not redirect；第二版直连 AVPlayer readyToPlay
/// 解出 1920x1080 但 rate=0 一直 waiting（上游清单分片 URI 是协议相对 //host 形式、
/// MEDIA-SEQUENCE 恒 0，疑 AVPlayer 对上游清单形态处理异常）。
///
/// 本层自己轮询上游 m3u8、拉分片、AES-128 解密，在 127.0.0.1 起 HTTP 服务托管
/// 重写清单（无 EXT-X-KEY、本地相对 URI、sequence 正常推进）+ 明文 TS 分片，
/// AVPlayer 只播本地标准 HLS，绕开 -12881 与上游清单形态问题。
/// 诊断只报计数与状态，不回显签名。
final class LocalHLSServer: @unchecked Sendable {
    var onDiag: ((String) -> Void)?
    /// 第五版：解密后的明文 TS 分片直接交给自研解复用/显示层。
    var onSegment: ((Data) -> Void)?

    private let upstream: URL
    private var listener: NWListener?
    private var pollTask: Task<Void, Never>?
    private let lock = NSLock()

    // 以下状态均由 lock 保护
    private var segments: [(index: Int, duration: Double, data: Data)] = []
    private var seenURIs: Set<String> = []
    private var nextIndex = 0
    private var targetDuration = 3
    private var manifestPolls = 0
    private var fetchedCount = 0
    private var decryptedCount = 0
    private var lastSequence = -1
    private var lastNewSegmentAt = Date()
    private var keyCache: [String: Data] = [:]
    private var stopped = false

    init(upstream: URL) { self.upstream = upstream }

    /// 启动监听并等首批分片就绪，返回本地清单 URL。
    func start() async throws -> URL {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params, on: .any)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] conn in
            self?.handle(conn)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { cont in
            var resumed = false
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if !resumed, let p = listener.port {
                        resumed = true
                        cont.resume(returning: p.rawValue)
                    }
                case .failed(let err):
                    if !resumed {
                        resumed = true
                        cont.resume(throwing: err)
                    }
                default:
                    break
                }
            }
            listener.start(queue: DispatchQueue(label: "xiaozhi.localhls.listener"))
        }
        pollTask = Task { [weak self] in await self?.pollLoop() }
        // 等首批分片（最多约 12 秒），有 1 个就先开播，后续轮询补
        for _ in 0..<24 {
            lock.lock(); let ready = !segments.isEmpty; lock.unlock()
            if ready { break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        lock.lock(); let count = segments.count; lock.unlock()
        onDiag?("本地服务：已启动 127.0.0.1:\(port)，首批分片 \(count) 个")
        return URL(string: "http://127.0.0.1:\(port)/playlist.m3u8")!
    }

    /// 第五版只轮询拉分片解密、经 onSegment 交给自研显示层，不再起 HTTP 服务。
    func startPollingOnly() {
        pollTask = Task { [weak self] in await self?.pollLoop() }
        onDiag?("分片拉取：轮询上游清单+AES 解密，喂自研解码显示层（第五版）")
    }

    func stop() {
        lock.lock(); stopped = true; lock.unlock()
        pollTask?.cancel()
        listener?.cancel()
        listener = nil
    }

    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }

    // MARK: - 上游轮询

    private func pollLoop() async {
        while !Task.isCancelled && !isStopped {
            await pollOnce()
            emitStats()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    private func emitStats() {
        lock.lock()
        let polls = manifestPolls, seq = lastSequence
        let fetched = fetchedCount, decrypted = decryptedCount
        let idle = Int(Date().timeIntervalSince(lastNewSegmentAt))
        let held = segments.count
        lock.unlock()
        onDiag?("分片拉取：清单轮询 \(polls) 次，sequence \(seq)，分片已拉 \(fetched)/解密 \(decrypted)，缓存 \(held) 个，最近新分片 \(idle) 秒前")
    }

    private func pollOnce() async {
        var req = URLRequest(url: upstream)
        req.timeoutInterval = 10
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8) else {
            onDiag?("本地服务错误：上游清单拉取失败（地址可能过期）")
            return
        }
        lock.lock(); manifestPolls += 1; lock.unlock()

        var mediaSeq = 0
        var keyLine: String? = nil
        var pendingDuration: Double? = nil
        var entries: [(uri: String, duration: Double, seq: Int)] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
                mediaSeq = Int(line.dropFirst("#EXT-X-MEDIA-SEQUENCE:".count)) ?? 0
            } else if line.hasPrefix("#EXT-X-TARGETDURATION:") {
                if let v = Int(line.dropFirst("#EXT-X-TARGETDURATION:".count)) {
                    lock.lock(); targetDuration = max(1, v); lock.unlock()
                }
            } else if line.hasPrefix("#EXT-X-KEY") {
                keyLine = line
            } else if line.hasPrefix("#EXTINF:") {
                let num = line.dropFirst("#EXTINF:".count).split(separator: ",").first ?? ""
                pendingDuration = Double(num)
            } else if !line.hasPrefix("#") {
                entries.append((uri: line, duration: pendingDuration ?? 3,
                                seq: mediaSeq + entries.count))
                pendingDuration = nil
            }
        }
        lock.lock(); lastSequence = mediaSeq; lock.unlock()

        for entry in entries {
            if isStopped { return }
            lock.lock()
            let seen = seenURIs.contains(entry.uri)
            if !seen { seenURIs.insert(entry.uri) }
            lock.unlock()
            if seen { continue }
            await fetchSegment(entry: entry, keyLine: keyLine)
        }
    }

    private func fetchSegment(entry: (uri: String, duration: Double, seq: Int),
                              keyLine: String?) async {
        guard let url = HLSRewrite.resolve(uri: entry.uri, manifestURL: upstream,
                                           appendSign: false) else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count >= 188 else {
            onDiag?("本地服务错误：分片拉取失败（seq \(entry.seq)）")
            return
        }
        lock.lock(); fetchedCount += 1; lock.unlock()

        var plain: Data? = nil
        var ivNote = "明文"
        if data.first == 0x47, TSProbe.syncRatio(of: data) > 0.9 {
            plain = data
        } else if let keyLine, let keyURI = HLSRewrite.extractURI(keyLine),
                  let key = await fetchKey(uri: keyURI) {
            // IV 规则核对：上游 sequence 恒 0、新分片恒在清单第 2 位（seq=1），
            // IV 可能按清单 IV / seq / 本地递增序号。逐候选解密，用 TS 同步字节
            // 占比验证哪种对（错 IV 只坏首个 16 字节块，首字节校验不够）。
            lock.lock(); let localIndex = nextIndex; lock.unlock()
            let candidates: [(String, Data)] = [
                ("清单/seq=\(entry.seq)", Self.parseIV(keyLine: keyLine, sequence: entry.seq)),
                ("本地序号=\(localIndex)", Self.parseIV(keyLine: "", sequence: localIndex)),
                ("seq+1", Self.parseIV(keyLine: "", sequence: entry.seq + 1)),
                ("全零", Data(count: 16)),
            ]
            var best: (Data, Double, String)? = nil
            for (label, iv) in candidates {
                guard let out = Self.aesDecrypt(data: data, key: key, iv: iv) else { continue }
                let ratio = TSProbe.syncRatio(of: out)
                if best == nil || ratio > best!.1 { best = (out, ratio, label) }
                if ratio > 0.99 { break }
            }
            if let best, best.1 > 0.5 {
                plain = best.0
                ivNote = "IV=\(best.2)，同步占比 \(Int(best.1 * 100))%"
                lock.lock(); decryptedCount += 1; lock.unlock()
            } else if let best {
                onDiag?("分片探针：解密同步占比仅 \(Int(best.1 * 100))%（最佳 IV=\(best.2)），分片不可用 seq \(entry.seq)")
            }
        }
        guard let plain, plain.first == 0x47 else {
            onDiag?("本地服务错误：分片解密后不是 TS（seq \(entry.seq)，首字节 \(data.first.map { String(format: "0x%02x", $0) } ?? "?")）")
            return
        }
        lock.lock()
        let index = nextIndex
        nextIndex += 1
        segments.append((index: index, duration: entry.duration, data: plain))
        if segments.count > 12 { segments.removeFirst(segments.count - 12) }
        lastNewSegmentAt = Date()
        lock.unlock()
        onDiag?("分片探针：#\(index) \(plain.count / 1024)KB，\(ivNote)")
        onSegment?(plain)
    }

    private func fetchKey(uri: String) async -> Data? {
        lock.lock(); let cached = keyCache[uri]; lock.unlock()
        if let cached { return cached }
        guard let url = HLSRewrite.resolve(uri: uri, manifestURL: upstream,
                                           appendSign: false) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count == 16 else {
            onDiag?("本地服务错误：密钥拉取失败")
            return nil
        }
        lock.lock(); keyCache[uri] = data; lock.unlock()
        return data
    }

    static func parseIV(keyLine: String, sequence: Int) -> Data {
        if let r = keyLine.range(of: "IV=") {
            var hex = String(keyLine[r.upperBound...]).components(separatedBy: ",").first ?? ""
            hex = hex.trimmingCharacters(in: .whitespaces)
            if hex.lowercased().hasPrefix("0x") { hex = String(hex.dropFirst(2)) }
            var bytes: [UInt8] = []
            var idx = hex.startIndex
            while idx < hex.endIndex,
                  let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex),
                  let b = UInt8(hex[idx..<next], radix: 16) {
                bytes.append(b)
                idx = next
            }
            if bytes.count == 16 { return Data(bytes) }
        }
        var iv = [UInt8](repeating: 0, count: 16)
        var seq = UInt64(max(0, sequence))
        for i in stride(from: 15, through: 8, by: -1) {
            iv[i] = UInt8(seq & 0xff)
            seq >>= 8
        }
        return Data(iv)
    }

    /// AES-128-CBC 全分片解密：先按 PKCS7，失败再无填充解密并截到 188 整数倍。
    static func aesDecrypt(data: Data, key: Data, iv: Data) -> Data? {
        if let out = crypt(data: data, key: key, iv: iv, options: CCOptions(kCCOptionPKCS7Padding)),
           out.first == 0x47 {
            return out
        }
        let usable = data.count / 16 * 16
        guard usable > 0,
              let out = crypt(data: data.prefix(usable), key: key, iv: iv, options: 0),
              out.first == 0x47 else { return nil }
        let tsLength = out.count / 188 * 188
        return tsLength > 0 ? out.prefix(tsLength) : out
    }

    private static func crypt(data: Data, key: Data, iv: Data, options: CCOptions) -> Data? {
        var out = Data(count: data.count + 16)
        var moved = 0
        let status = out.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    iv.withUnsafeBytes { ivPtr in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                                options,
                                keyPtr.baseAddress, key.count,
                                ivPtr.baseAddress,
                                inPtr.baseAddress, data.count,
                                outPtr.baseAddress, data.count + 16,
                                &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess, moved > 0 else { return nil }
        return out.prefix(moved)
    }

    // MARK: - 本地清单

    private func playlistText() -> String {
        lock.lock()
        let held = Array(segments.suffix(6))
        let target = targetDuration
        lock.unlock()
        var lines = ["#EXTM3U",
                     "#EXT-X-VERSION:3",
                     "#EXT-X-TARGETDURATION:\(target)",
                     "#EXT-X-MEDIA-SEQUENCE:\(held.first?.index ?? 0)"]
        for seg in held {
            lines.append(String(format: "#EXTINF:%.3f,", seg.duration))
            lines.append("seg/\(seg.index).ts")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private func segmentData(index: Int) -> Data? {
        lock.lock(); defer { lock.unlock() }
        return segments.first { $0.index == index }?.data
    }

    // MARK: - HTTP 服务

    private func handle(_ conn: NWConnection) {
        conn.start(queue: DispatchQueue(label: "xiaozhi.localhls.conn"))
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self, let data, let text = String(data: data, encoding: .utf8) else {
                conn.cancel()
                return
            }
            let firstLine = text.components(separatedBy: "\r\n").first ?? ""
            let parts = firstLine.split(separator: " ")
            let path = parts.count >= 2 ? String(parts[1]) : "/"
            var range: (Int, Int?)? = nil
            for line in text.components(separatedBy: "\r\n") where line.lowercased().hasPrefix("range:") {
                // Range: bytes=start-end
                let value = line.dropFirst("range:".count)
                    .trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: "bytes=", with: "")
                let bounds = value.split(separator: "-", omittingEmptySubsequences: false)
                if bounds.count == 2, let start = Int(bounds[0]) {
                    range = (start, Int(bounds[1]))
                }
            }
            self.respond(conn, path: path, range: range)
        }
    }

    private func respond(_ conn: NWConnection, path: String, range: (Int, Int?)?) {
        let body: Data?
        let contentType: String
        if path.hasPrefix("/playlist.m3u8") {
            body = Data(playlistText().utf8)
            contentType = "application/vnd.apple.mpegurl"
        } else if path.hasPrefix("/seg/"),
                  let index = Int(path.dropFirst("/seg/".count)
                      .replacingOccurrences(of: ".ts", with: "")
                      .split(separator: "?").first ?? "") {
            body = segmentData(index: index)
            contentType = "video/MP2T"
        } else {
            body = nil
            contentType = "text/plain"
        }
        guard let full = body else {
            let head = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            conn.send(content: Data(head.utf8), completion: .contentProcessed { _ in conn.cancel() })
            return
        }
        var status = "200 OK"
        var payload = full
        var extra = ""
        if let (start, endOpt) = range, start < full.count {
            let end = min(endOpt ?? (full.count - 1), full.count - 1)
            if end >= start {
                payload = full.subdata(in: start..<(end + 1))
                status = "206 Partial Content"
                extra = "Content-Range: bytes \(start)-\(end)/\(full.count)\r\n"
            }
        }
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(payload.count)\r\n\(extra)Cache-Control: no-cache\r\nConnection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(payload)
        conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
    }
}
