import Foundation
import AVFoundation
import CommonCrypto

/// 第三版 HLS 代理层。
///
/// 第二版实测：m3u8 拉取 200、清单带 EXT-X-KEY AES-128、presentationSize 已解出
/// 1920x1080、已下载 310KB，但 rate=0 一直 waiting、画面全黑。
/// 怀疑点：涂鸦取流地址靠 query 里的 signInfo 鉴权，AVPlayer 按清单里的相对 URI
/// 拉密钥/分片时不会自动把 m3u8 的 signInfo 带过去，密钥拉取被拒就会卡在 waiting。
///
/// 本层用 AVAssetResourceLoaderDelegate 自定义 scheme 拦截全部请求：
/// 清单每次现拉现重写，密钥/分片/init 段 URI 改写成自定义 scheme，
/// 真正拉取时解析回上游绝对地址并补上 signInfo 再喂给 AVPlayer。
/// 诊断只报结构与状态，绝不回显签名值。
enum HLSRewrite {
    static let scheme = "xiaozhihls"
    static var playlistURL: URL { URL(string: "\(scheme)://hls/playlist.m3u8")! }

    private static func b64url(_ s: String) -> String {
        Data(s.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func unb64url(_ s: String) -> String? {
        var t = s.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        guard let d = Data(base64Encoded: t) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// kind: k=密钥 s=分片 m=init段/子清单
    static func customURL(kind: String, uri: String) -> String {
        "\(scheme)://hls/\(kind)/\(b64url(uri))"
    }

    static func rewrite(manifest: String) -> String {
        manifest.components(separatedBy: .newlines).map { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return raw }
            if line.hasPrefix("#") {
                let kind: String?
                if line.hasPrefix("#EXT-X-KEY") { kind = "k" }
                else if line.hasPrefix("#EXT-X-MAP") || line.hasPrefix("#EXT-X-MEDIA") { kind = "m" }
                else { kind = nil }
                guard let kind, let uri = extractURI(line) else { return raw }
                return raw.replacingOccurrences(of: "URI=\"\(uri)\"",
                                                with: "URI=\"\(customURL(kind: kind, uri: uri))\"")
            }
            return customURL(kind: "s", uri: line)
        }.joined(separator: "\n")
    }

    static func extractURI(_ line: String) -> String? {
        guard let r = line.range(of: "URI=\"") else { return nil }
        let rest = line[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    /// 把相对/绝对 URI 解析到上游，并把清单地址的 signInfo 补到 query（已有则不重复）。
    static func resolve(uri: String, manifestURL: URL, appendSign: Bool = true) -> URL? {
        guard var url = URL(string: uri, relativeTo: manifestURL)?.absoluteURL else { return nil }
        if appendSign,
           let sign = URLComponents(url: manifestURL, resolvingAgainstBaseURL: false)?
               .queryItems?.first(where: { $0.name == "signInfo" }),
           var comp = URLComponents(url: url, resolvingAgainstBaseURL: false),
           !(comp.queryItems?.contains(where: { $0.name == "signInfo" }) ?? false) {
            comp.queryItems = (comp.queryItems ?? []) + [sign]
            if let u = comp.url { url = u }
        }
        return url
    }

    /// URI 结构打码描述：scheme/host/尾段(打码)/有无 query，不露签名值。
    static func describe(uri: String, manifestURL: URL) -> String {
        let resolved = URL(string: uri, relativeTo: manifestURL)?.absoluteURL
        let isRelative = URL(string: uri)?.scheme == nil
        let host = resolved?.host ?? "?"
        let tail = resolved?.lastPathComponent ?? "?"
        let hasQuery = !(resolved?.query ?? "").isEmpty
        let tailMasked = tail.count > 10 ? Mask.middle(tail, keep: 3) : tail
        return "\(isRelative ? "相对" : (resolved?.scheme ?? "?"))://\(host)/…/\(tailMasked)，\(hasQuery ? "自带 query" : "无 query")"
    }
}

final class HLSResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    private let upstreamManifestURL: URL
    var onDiag: ((String) -> Void)?

    private let lock = NSLock()
    private var playlistFetches = 0
    private var keyFetches = 0
    private var segmentFetches = 0

    init(upstreamManifestURL: URL) {
        self.upstreamManifestURL = upstreamManifestURL
    }

    func makeAsset() -> AVURLAsset {
        let asset = AVURLAsset(url: HLSRewrite.playlistURL)
        asset.resourceLoader.setDelegate(self, queue: DispatchQueue(label: "xiaozhi.hls.loader"))
        return asset
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = loadingRequest.request.url, url.scheme == HLSRewrite.scheme else { return false }
        Task { await self.serve(loadingRequest, url: url) }
        return true
    }

    private func bump(_ keyPath: ReferenceWritableKeyPath<HLSResourceLoader, Int>) -> Int {
        lock.lock(); defer { lock.unlock() }
        self[keyPath: keyPath] += 1
        return self[keyPath: keyPath]
    }

    private func fetch(_ url: URL) async -> (Data?, Int, String?) {
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0, nil)
        } catch {
            return (nil, 0, error.localizedDescription)
        }
    }

    private func serve(_ loadingRequest: AVAssetResourceLoadingRequest, url: URL) async {
        let parts = url.pathComponents.filter { $0 != "/" }
        if parts == ["playlist.m3u8"] {
            let n = bump(\.playlistFetches)
            let (data, http, err) = await fetch(upstreamManifestURL)
            guard let data, http == 200, let text = String(data: data, encoding: .utf8) else {
                onDiag?("代理清单：第 \(n) 次拉取失败 HTTP \(http)\(err.map { " \($0)" } ?? "")")
                loadingRequest.finishLoading(with: NSError(domain: "HLSProxy", code: http,
                                                           userInfo: [NSLocalizedDescriptionKey: "清单拉取失败 HTTP \(http)"]))
                return
            }
            let rewritten = HLSRewrite.rewrite(manifest: text)
            onDiag?("代理清单：第 \(n) 次拉取成功（重写密钥/分片地址并补 signInfo）")
            respond(loadingRequest, data: Data(rewritten.utf8),
                    contentType: "application/vnd.apple.mpegurl")
            return
        }

        guard parts.count == 2, let uri = HLSRewrite.unb64url(parts[1]) else {
            loadingRequest.finishLoading(with: NSError(domain: "HLSProxy", code: -1,
                                                       userInfo: [NSLocalizedDescriptionKey: "代理地址解析失败"]))
            return
        }
        let kind = parts[0]
        guard let upstream = HLSRewrite.resolve(uri: uri, manifestURL: upstreamManifestURL) else {
            loadingRequest.finishLoading(with: NSError(domain: "HLSProxy", code: -2,
                                                       userInfo: [NSLocalizedDescriptionKey: "上游地址解析失败"]))
            return
        }
        var (data, http, err) = await fetch(upstream)
        if kind == "k" {
            let n = bump(\.keyFetches)
            if http != 200, let plain = HLSRewrite.resolve(uri: uri, manifestURL: upstreamManifestURL,
                                                            appendSign: false) {
                // 补签被拒时再试不补签，分清是签名问题还是密钥本身问题
                let retry = await fetch(plain)
                onDiag?("代理密钥：第 \(n) 次补 signInfo HTTP \(http)，不补签重试 HTTP \(retry.1)，\(retry.0?.count ?? 0) 字节")
                if retry.1 == 200 { data = retry.0; http = retry.1; err = retry.2 }
            } else {
                onDiag?("代理密钥：第 \(n) 次拉取 HTTP \(http)，\(data?.count ?? 0) 字节（AES-128 应为 16）")
            }
        } else {
            let n = bump(\.segmentFetches)
            if n <= 3 || http != 200 {
                onDiag?("代理分片：第 \(n) 次拉取 HTTP \(http)，\((data?.count ?? 0) / 1024)KB\(err.map { " \($0)" } ?? "")")
            }
        }
        guard let data, http == 200 else {
            loadingRequest.finishLoading(with: NSError(domain: "HLSProxy", code: http,
                                                       userInfo: [NSLocalizedDescriptionKey: "上游拉取失败 HTTP \(http)"]))
            return
        }
        let contentType = kind == "k" ? "application/octet-stream"
            : (uri.lowercased().contains(".m3u8") ? "application/vnd.apple.mpegurl" : "video/MP2T")
        respond(loadingRequest, data: data, contentType: contentType)
    }

    private func respond(_ loadingRequest: AVAssetResourceLoadingRequest, data: Data, contentType: String) {
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = contentType
            info.contentLength = Int64(data.count)
            info.isByteRangeAccessSupported = false
        }
        if let dataRequest = loadingRequest.dataRequest {
            let offset = Int(dataRequest.requestedOffset)
            if offset < data.count {
                let length = dataRequest.requestedLength > 0
                    ? min(dataRequest.requestedLength, data.count - offset)
                    : data.count - offset
                dataRequest.respond(with: data.subdata(in: offset..<(offset + length)))
            }
        }
        loadingRequest.finishLoading()
    }
}

/// 清单结构 + 密钥/分片解密探针：一次分清 key 拉取、AES 解密、TS 封装与编码。
enum HLSProbe {
    static func lines(manifestURL: URL) async -> [String] {
        var out: [String] = []
        var req = URLRequest(url: manifestURL)
        req.timeoutInterval = 15
        let manifestData: Data
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let http = (response as? HTTPURLResponse)?.statusCode ?? 0
            manifestData = data
            out.append("m3u8 拉取：HTTP \(http)，\(data.count) 字节，主机 \(manifestURL.host ?? "?")")
            if http != 200 { return out + ["清单异常：HTTP 非 200，地址可能已过期/被拒"] }
        } catch {
            return ["m3u8 拉取失败：\(error.localizedDescription)"]
        }
        let text = String(data: manifestData, encoding: .utf8) ?? ""
        let all = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let segments = all.filter { !$0.hasPrefix("#") }
        let streamInfs = all.filter { $0.hasPrefix("#EXT-X-STREAM-INF") }
        out.append("清单：\(all.count) 行，分片 \(segments.count) 个，子清单 \(streamInfs.count) 个")
        for line in streamInfs.prefix(2) {
            let kept = line.components(separatedBy: ",").filter {
                $0.contains("CODECS") || $0.contains("RESOLUTION") || $0.contains("BANDWIDTH")
            }
            out.append("子清单参数：" + (kept.isEmpty ? "（无 CODECS/RESOLUTION）" : kept.joined(separator: ",")))
        }
        if let d = all.first(where: { $0.hasPrefix("#EXT-X-TARGETDURATION") }) { out.append(d) }
        let mediaSeq = all.first { $0.hasPrefix("#EXT-X-MEDIA-SEQUENCE") }
        if let mediaSeq { out.append(mediaSeq) }
        if let firstSeg = segments.first {
            out.append("分片 URI 结构：\(HLSRewrite.describe(uri: firstSeg, manifestURL: manifestURL))")
        }

        guard let keyLine = all.first(where: { $0.hasPrefix("#EXT-X-KEY") }),
              let keyURI = HLSRewrite.extractURI(keyLine) else {
            out.append("清单加密：无 EXT-X-KEY")
            return out
        }
        let method = keyLine.components(separatedBy: ",").first { $0.contains("METHOD") } ?? "METHOD=?"
        out.append("清单加密：\(method)，key URI 结构：\(HLSRewrite.describe(uri: keyURI, manifestURL: manifestURL))")

        // 密钥探针：先按清单原样拉，失败/长度不对再补 signInfo 拉，对比验证假设
        var keyData: Data? = nil
        if let plain = HLSRewrite.resolve(uri: keyURI, manifestURL: manifestURL, appendSign: false) {
            let (d, http, _) = await fetch(plain)
            out.append("密钥探针（原样不补签）：HTTP \(http)，\(d?.count ?? 0) 字节")
            if http == 200, d?.count == 16 { keyData = d }
        }
        if keyData == nil, let signed = HLSRewrite.resolve(uri: keyURI, manifestURL: manifestURL) {
            let (d, http, _) = await fetch(signed)
            out.append("密钥探针（补 signInfo）：HTTP \(http)，\(d?.count ?? 0) 字节")
            if http == 200, d?.count == 16 { keyData = d }
        }
        guard let key = keyData else {
            out.append("密钥探针结论：两种拉法都没拿到 16 字节密钥，黑屏根源在密钥拉取")
            return out
        }
        out.append("密钥探针结论：已拿到 16 字节密钥")

        // 分片解密探针：拉首分片，AES-128-CBC 解密，验 TS 同步字节并读 PMT 编码类型
        guard let firstSeg = segments.first,
              let segURL = HLSRewrite.resolve(uri: firstSeg, manifestURL: manifestURL) else { return out }
        let (segData, segHTTP, _) = await fetch(segURL)
        out.append("分片探针：HTTP \(segHTTP)，\((segData?.count ?? 0) / 1024)KB")
        guard let seg = segData, segHTTP == 200, seg.count >= 188 else { return out }
        if seg.first == 0x47 {
            out.append("分片探针结论：首字节即 TS 同步字节 0x47，分片未加密或已明文")
            out.append(contentsOf: tsStreamTypes(seg))
            return out
        }
        let iv = parseIV(keyLine: keyLine, mediaSeqLine: mediaSeq)
        guard let plain = aesCBCDecrypt(data: seg, key: key, iv: iv) else {
            out.append("分片探针结论：AES 解密调用失败")
            return out
        }
        let syncOK = plain.first == 0x47 && (plain.count <= 188 || plain[188] == 0x47)
        out.append("分片探针结论：解密后首字节 0x\(String(format: "%02x", plain.first ?? 0))，TS 同步\(syncOK ? "正常，密钥与分片匹配" : "异常，密钥/IV 不匹配")")
        if syncOK { out.append(contentsOf: tsStreamTypes(plain)) }
        return out
    }

    private static func fetch(_ url: URL) async -> (Data?, Int, String?) {
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0, nil)
        } catch {
            return (nil, 0, error.localizedDescription)
        }
    }

    private static func parseIV(keyLine: String, mediaSeqLine: String?) -> Data {
        if let r = keyLine.range(of: "IV=") {
            var hex = String(keyLine[r.upperBound...]).components(separatedBy: ",").first ?? ""
            hex = hex.trimmingCharacters(in: .whitespaces)
            if hex.lowercased().hasPrefix("0x") { hex = String(hex.dropFirst(2)) }
            var bytes: [UInt8] = []
            var idx = hex.startIndex
            while idx < hex.endIndex, let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex),
                  let b = UInt8(hex[idx..<next], radix: 16) {
                bytes.append(b)
                idx = next
            }
            if bytes.count == 16 { return Data(bytes) }
        }
        // 无 IV 时按 HLS 规范用 media sequence 作 IV（大端）
        let seq = mediaSeqLine.flatMap { UInt64($0.components(separatedBy: ":").last ?? "") } ?? 0
        var iv = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 { iv[15 - i] = UInt8((seq >> (8 * i)) & 0xff) }
        return Data(iv)
    }

    private static func aesCBCDecrypt(data: Data, key: Data, iv: Data) -> Data? {
        let blockCount = min(data.count, 188 * 40) / 16 * 16
        guard blockCount > 0 else { return nil }
        var out = Data(count: blockCount)
        var moved = 0
        let status = out.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    iv.withUnsafeBytes { ivPtr in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(0),
                                keyPtr.baseAddress, key.count,
                                ivPtr.baseAddress,
                                inPtr.baseAddress, blockCount,
                                outPtr.baseAddress, blockCount,
                                &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess, moved > 0 else { return nil }
        return out.prefix(moved)
    }

    /// 解析 TS PAT/PMT，报流类型（0x1b=H.264，0x24=H.265，0x0f=AAC，0x06=私有/字幕等）
    private static func tsStreamTypes(_ data: Data) -> [String] {
        let bytes = [UInt8](data.prefix(188 * 60))
        var pmtPID: Int? = nil
        var types: [Int] = []
        var offset = 0
        while offset + 188 <= bytes.count {
            defer { offset += 188 }
            guard bytes[offset] == 0x47 else { continue }
            let pid = (Int(bytes[offset + 1] & 0x1f) << 8) | Int(bytes[offset + 2])
            let adaptation = Int(bytes[offset + 3] >> 4) & 0x3
            var p = offset + 4
            if adaptation == 2 { continue }
            if adaptation == 3 {
                guard p < offset + 188 else { continue }
                p += 1 + Int(bytes[p])
            }
            guard p < offset + 188 else { continue }
            let payloadStart = (bytes[offset + 1] & 0x40) != 0
            if pid == 0, payloadStart {
                p += 1 + Int(bytes[p]) // pointer_field
                guard p < offset + 188 else { continue }
                guard p + 12 <= offset + 188, bytes[p] == 0x00 else { continue }
                let sectionLength = (Int(bytes[p + 1] & 0x0f) << 8) | Int(bytes[p + 2])
                var q = p + 8
                let end = min(p + 3 + sectionLength - 4, offset + 188)
                while q + 4 <= end {
                    let program = (Int(bytes[q]) << 8) | Int(bytes[q + 1])
                    let ppid = (Int(bytes[q + 2] & 0x1f) << 8) | Int(bytes[q + 3])
                    if program != 0 { pmtPID = ppid }
                    q += 4
                }
            } else if let pmt = pmtPID, pid == pmt, payloadStart {
                p += 1 + Int(bytes[p])
                guard p < offset + 188 else { continue }
                guard p + 12 <= offset + 188, bytes[p] == 0x02 else { continue }
                let sectionLength = (Int(bytes[p + 1] & 0x0f) << 8) | Int(bytes[p + 2])
                let programInfoLength = (Int(bytes[p + 10] & 0x0f) << 8) | Int(bytes[p + 11])
                var q = p + 12 + programInfoLength
                let end = min(p + 3 + sectionLength - 4, offset + 188)
                while q + 5 <= end {
                    types.append(Int(bytes[q]))
                    let esInfoLength = (Int(bytes[q + 3] & 0x0f) << 8) | Int(bytes[q + 4])
                    q += 5 + esInfoLength
                }
                break
            }
        }
        if types.isEmpty { return ["TS 解析：未读到 PMT 流类型（分片开头可能无 PAT/PMT）"] }
        let names = types.map { t -> String in
            switch t {
            case 0x1b: return "H.264"
            case 0x24: return "H.265"
            case 0x0f, 0x11: return "AAC"
            case 0x03, 0x04: return "MP3"
            case 0x06: return "私有流"
            default: return String(format: "0x%02x", t)
            }
        }
        return ["TS 流类型：\(names.joined(separator: " + "))"]
    }
}
