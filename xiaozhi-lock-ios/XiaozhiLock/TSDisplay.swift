import Foundation
import AVFoundation
import CoreMedia
import Network
import CryptoKit

/// 第五版猫眼自研解码显示。
///
/// 第四版实测：本地服务分片已拉 10/解密 10，AVPlayer readyToPlay、rate=1.0、
/// currentTime 前进到 13.9 秒、presentationSize 1920x1080，但画面仍黑并报 -12971。
/// 时间在走却黑，说明 AVPlayer 对这路 TS 的时间戳/分片衔接处理不可靠，
/// 第五版不再靠 AVPlayer 猜：自己 TS 解复用提取 H.264，喂 AVSampleBufferDisplayLayer。
/// AAC 本版先不播（静音），声音开关保留、不挡画面。

/// 单分片探针结果（解密后校验）。
struct TSProbe {
    var syncRatio: Double = 0
    var hasPAT = false
    var hasPMT = false
    var videoPES = 0
    var audioPES = 0
    var keyframes = 0
    var ptsFirst: Double? = nil
    var ptsLast: Double? = nil

    static func syncRatio(of data: Data) -> Double {
        guard data.count >= 188 else { return 0 }
        var ok = 0, total = 0
        var i = 0
        while i + 188 <= data.count {
            total += 1
            if data[i] == 0x47 { ok += 1 }
            i += 188
        }
        return total > 0 ? Double(ok) / Double(total) : 0
    }
}

/// TS 解复用器：PAT/PMT 找视频 PID，PES 重组，H.264 Annex B 转 AVCC，
/// SPS/PPS 建格式描述，产出可直接 enqueue 的 CMSampleBuffer。
final class TSDemuxer: @unchecked Sendable {
    /// (sampleBuffer, 单调化后的 PTS 秒, 单调化后的 DTS 秒(无则同 PTS), 是否关键帧, 格式描述)
    var onFrame: ((CMSampleBuffer, Double, Double, Bool, CMVideoFormatDescription) -> Void)?

    private(set) var probe = TSProbe()
    private(set) var segmentsFed = 0
    private(set) var framesProduced = 0
    private(set) var spsPpsReady = false
    private(set) var dimensions: (Int, Int)? = nil

    private var pmtPID: Int? = nil
    private var videoPID: Int? = nil
    private var audioPID: Int? = nil
    private var pesBuffers: [Int: Data] = [:]
    private var pesPTS: [Int: Double] = [:]
    private var pesDTS: [Int: Double] = [:]
    private var sps: Data? = nil
    private var pps: Data? = nil
    private var formatDesc: CMVideoFormatDescription? = nil
    private var lastRawPTS: Double? = nil
    private var ptsOffset: Double = 0
    private var lastOutPTS: Double = 0

    func feed(segment: Data) {
        segmentsFed += 1
        probe.syncRatio = TSProbe.syncRatio(of: segment)
        var i = 0
        while i + 188 <= segment.count {
            let pkt = segment.subdata(in: i..<(i + 188))
            handle(packet: pkt)
            i += 188
        }
    }

    private func handle(packet: Data) {
        guard packet.count == 188, packet[0] == 0x47 else { return }
        let pusi = packet[1] & 0x40 != 0
        let pid = (Int(packet[1] & 0x1f) << 8) | Int(packet[2])
        let afc = (packet[3] >> 4) & 0x3
        var offset = 4
        if afc == 2 { return }
        if afc == 3 {
            offset += 1 + Int(packet[4])
            if offset >= 188 { return }
        }
        let payload = packet.subdata(in: offset..<188)

        if pid == 0 {
            probe.hasPAT = true
            parsePAT(payload, pusi: pusi)
            return
        }
        if pid == pmtPID {
            probe.hasPMT = true
            parsePMT(payload, pusi: pusi)
            return
        }
        guard pid == videoPID || pid == audioPID else { return }

        if pusi {
            flushPES(pid: pid)
            pesBuffers[pid] = payload
            let timing = Self.parsePESTiming(payload)
            pesPTS[pid] = timing.pts ?? pesPTS[pid]
            pesDTS[pid] = timing.dts ?? pesDTS[pid]
        } else if pesBuffers[pid] != nil {
            pesBuffers[pid]?.append(payload)
        }
    }

    private func parsePAT(_ payload: Data, pusi: Bool) {
        var start = 0
        if pusi, !payload.isEmpty { start = 1 + Int(payload[0]) }
        guard payload.count > start + 12, payload[start] == 0x00 else { return }
        let sectionLength = (Int(payload[start + 1] & 0x0f) << 8) | Int(payload[start + 2])
        let end = min(payload.count, start + 3 + sectionLength - 4)
        var i = start + 8
        while i + 4 <= end {
            let program = (Int(payload[i]) << 8) | Int(payload[i + 1])
            let pid = (Int(payload[i + 2] & 0x1f) << 8) | Int(payload[i + 3])
            if program != 0 { pmtPID = pid }
            i += 4
        }
    }

    private func parsePMT(_ payload: Data, pusi: Bool) {
        var start = 0
        if pusi, !payload.isEmpty { start = 1 + Int(payload[0]) }
        guard payload.count > start + 12, payload[start] == 0x02 else { return }
        let sectionLength = (Int(payload[start + 1] & 0x0f) << 8) | Int(payload[start + 2])
        let programInfoLength = (Int(payload[start + 10] & 0x0f) << 8) | Int(payload[start + 11])
        let end = min(payload.count, start + 3 + sectionLength - 4)
        var i = start + 12 + programInfoLength
        while i + 5 <= end {
            let streamType = payload[i]
            let pid = (Int(payload[i + 1] & 0x1f) << 8) | Int(payload[i + 2])
            let esInfoLength = (Int(payload[i + 3] & 0x0f) << 8) | Int(payload[i + 4])
            switch streamType {
            case 0x1b: videoPID = pid                 // H.264
            case 0x0f, 0x11, 0x03, 0x04: audioPID = pid // AAC / MP3
            default: break
            }
            i += 5 + esInfoLength
        }
    }

    static func parsePESTiming(_ pes: Data) -> (pts: Double?, dts: Double?) {
        guard pes.count >= 14, pes[0] == 0, pes[1] == 0, pes[2] == 1 else { return (nil, nil) }
        let streamID = pes[3]
        if [0xbc, 0xbe, 0xbf, 0xf0, 0xf1, 0xff, 0xf2, 0xf8].contains(streamID) { return (nil, nil) }
        let ptsDtsFlags = pes[7] >> 6
        guard ptsDtsFlags == 2 || ptsDtsFlags == 3 else { return (nil, nil) }
        func decode(_ range: Range<Int>) -> Double {
            let b = [UInt8](pes[range])
            let v = (Int64(b[0] & 0x0e) << 29) | (Int64(b[1]) << 22)
                | (Int64(b[2] & 0xfe) << 14) | (Int64(b[3]) << 7) | Int64(b[4] >> 1)
            return Double(v) / 90000.0
        }
        let pts = decode(9..<14)
        // B 帧流 PTS 与 DTS 不同：解码必须按 DTS(到达)顺序，第六版按 PTS 排序喂
        // 显示层会打乱参考帧顺序，是黑屏嫌疑之一，第七版把 DTS 一并传出。
        let dts = (ptsDtsFlags == 3 && pes.count >= 19) ? decode(14..<19) : nil
        return (pts, dts)
    }

    private static func pesPayload(_ pes: Data) -> Data? {
        guard pes.count >= 9, pes[0] == 0, pes[1] == 0, pes[2] == 1 else { return nil }
        let streamID = pes[3]
        if [0xbc, 0xbe, 0xbf, 0xf0, 0xf1, 0xff, 0xf2, 0xf8].contains(streamID) {
            return pes.subdata(in: 6..<pes.count)
        }
        let headerLength = Int(pes[8])
        let start = 9 + headerLength
        guard start < pes.count else { return nil }
        return pes.subdata(in: start..<pes.count)
    }

    private func flushPES(pid: Int) {
        guard let pes = pesBuffers[pid], !pes.isEmpty else { return }
        pesBuffers[pid] = nil
        let pts = pesPTS[pid]
        let dts = pesDTS[pid]
        if pid == audioPID {
            probe.audioPES += 1
            return
        }
        guard pid == videoPID, let payload = Self.pesPayload(pes) else { return }
        probe.videoPES += 1
        if let pts {
            if probe.ptsFirst == nil { probe.ptsFirst = pts }
            probe.ptsLast = pts
        }
        emitFrame(annexB: payload, rawPTS: pts, rawDTS: dts)
    }

    /// 分片喂完后把残留 PES 冲出来（下一分片首包 PUSI 也会触发，这里保证尾帧不丢）。
    func flushPending() {
        if let v = videoPID { flushPES(pid: v) }
        if let a = audioPID { flushPES(pid: a) }
    }

    /// RTSP 路径：RTP 重组出的 Annex B 一帧直接进同一解码管线。
    func feedAnnexB(_ data: Data, pts: Double) {
        probe.videoPES += 1
        if probe.ptsFirst == nil { probe.ptsFirst = pts }
        probe.ptsLast = pts
        emitFrame(annexB: data, rawPTS: pts, rawDTS: pts)
    }

    private func emitFrame(annexB: Data, rawPTS: Double?, rawDTS: Double?) {
        let nals = Self.splitNALs(annexB)
        var avcc = Data()
        var isKey = false
        for nal in nals {
            guard let first = nal.first else { continue }
            switch first & 0x1f {
            case 7: sps = nal
            case 8: pps = nal
            case 9: continue // AUD 丢弃
            case 5:
                isKey = true
                Self.appendAVCC(&avcc, nal)
            case 1, 6:
                Self.appendAVCC(&avcc, nal)
            default:
                Self.appendAVCC(&avcc, nal)
            }
        }
        if isKey { probe.keyframes += 1 }
        guard !avcc.isEmpty else { return }
        if formatDesc == nil { buildFormatDesc() }
        guard let formatDesc else { return }

        // PTS 单调化：上游分片窗口滑动/时间戳跳变时重锚，避免显示层丢帧黑屏
        let raw = rawPTS ?? (lastRawPTS.map { $0 + 0.04 } ?? 0)
        if let last = lastRawPTS, raw < last - 0.5 || raw > last + 5 {
            ptsOffset = (lastOutPTS + 0.04) - raw
        }
        lastRawPTS = raw
        let outPTS = raw + ptsOffset
        lastOutPTS = outPTS

        let outDTS = (rawDTS ?? raw) + ptsOffset
        guard let sample = Self.makeSampleBuffer(avcc: avcc, format: formatDesc,
                                                 pts: outPTS, dts: outDTS) else { return }
        framesProduced += 1
        onFrame?(sample, outPTS, outDTS, isKey, formatDesc)
    }

    private func buildFormatDesc() {
        guard let sps, let pps else { return }
        var desc: CMVideoFormatDescription? = nil
        let status: OSStatus = sps.withUnsafeBytes { spsRaw in
            pps.withUnsafeBytes { ppsRaw in
                let pointers: [UnsafePointer<UInt8>] = [
                    spsRaw.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    ppsRaw.baseAddress!.assumingMemoryBound(to: UInt8.self),
                ]
                let sizes = [sps.count, pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: 2,
                    parameterSetPointers: pointers,
                    parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4,
                    formatDescriptionOut: &desc)
            }
        }
        if status == noErr, let desc {
            formatDesc = desc
            spsPpsReady = true
            let d = CMVideoFormatDescriptionGetDimensions(desc)
            dimensions = (Int(d.width), Int(d.height))
        }
    }

    static func splitNALs(_ data: Data) -> [Data] {
        var starts: [(index: Int, header: Int)] = []
        var i = 0
        let bytes = [UInt8](data)
        while i + 3 <= bytes.count {
            if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
                starts.append((i, 3))
                i += 3
            } else if i + 4 <= bytes.count, bytes[i] == 0, bytes[i + 1] == 0,
                      bytes[i + 2] == 0, bytes[i + 3] == 1 {
                starts.append((i, 4))
                i += 4
            } else {
                i += 1
            }
        }
        var nals: [Data] = []
        for (idx, s) in starts.enumerated() {
            let from = s.index + s.header
            let to = idx + 1 < starts.count ? starts[idx + 1].index : bytes.count
            if to > from { nals.append(Data(bytes[from..<to])) }
        }
        return nals
    }

    private static func appendAVCC(_ out: inout Data, _ nal: Data) {
        var len = UInt32(nal.count).bigEndian
        withUnsafeBytes(of: &len) { out.append(contentsOf: $0) }
        out.append(nal)
    }

    private static func makeSampleBuffer(avcc: Data, format: CMVideoFormatDescription,
                                         pts: Double, dts: Double) -> CMSampleBuffer? {
        var block: CMBlockBuffer? = nil
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil,
            blockLength: avcc.count, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: avcc.count,
            flags: 0, blockBufferOut: &block)
        guard status == noErr, let block else { return nil }
        status = avcc.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: avcc.count)
        }
        guard status == noErr else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 25),
            presentationTimeStamp: CMTime(seconds: pts, preferredTimescale: 90000),
            decodeTimeStamp: CMTime(seconds: dts, preferredTimescale: 90000))
        var sample: CMSampleBuffer? = nil
        var size = avcc.count
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: block,
            formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size,
            sampleBufferOut: &sample)
        guard status == noErr, let sample else { return nil }
        // 立即显示：播放节奏由上层按 PTS 墙钟 pacing 控制，不依赖显示层时钟
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0),
                                     to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}

// MARK: - RTSP 客户端（第八版：HLS 黑帧时换 RTSP 同管线解码）
// 最小实现：OPTIONS/DESCRIBE/SETUP(TCP interleaved)/PLAY，RTP H.264
// 单 NAL/STAP-A/FU-A 重组 Annex B，喂 TSDemuxer.feedAnnexB 同一硬解管线。

final class RTSPClient: @unchecked Sendable {
    var onDiag: ((String) -> Void)?
    var onAnnexB: ((Data, Double) -> Void)?

    private let url: URL
    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "rtsp.client")
    private var buffer = Data()
    private var cseq = 0
    private var sessionID = ""
    private var step = 0  // 0 OPTIONS 1 DESCRIBE 2 SETUP 3 PLAY 4 streaming
    private var trackControl = ""
    private var sdpSPS: Data? = nil
    private var sdpPPS: Data? = nil
    private var videoPayloadType: UInt8 = 96
    private var stopped = false
    private var rtpPackets = 0
    private var framesOut = 0
    private var firstTimestamp: UInt32? = nil
    private var auBuffer = Data()
    private var auTimestamp: UInt32? = nil
    private var fuBuffer = Data()
    private var keepaliveTimer: DispatchSourceTimer? = nil
    // 第九版 Digest 鉴权：官方 RTSP 地址形如 rtsps://echo:密码@主机:443/...
    // 第八版只发 Basic 且剥 userinfo 的 target 写法有 bug，DESCRIBE 401。
    private var digestRealm: String? = nil
    private var digestNonce: String? = nil
    private var digestQop: String? = nil
    private var digestOpaque: String? = nil
    private var digestAlgorithm = "MD5"
    private var digestNC = 0
    private var authRetriedSteps: Set<Int> = []
    private var lastRequest: (method: String, target: String, headers: [String])? = nil
    // 第十版 SETUP 400：第九版 Digest 已过 DESCRIBE，SETUP target 是
    // baseTarget(带 ?signInfo=...) + "/" + trackControl，query 夹在路径中间
    // 必然 400。改轨道段插到 query 之前，并备多候选逐个试。
    private var sessionControl = ""
    private var contentBase = ""
    private var setupCandidates: [(target: String, transport: String)] = []
    private var setupIndex = 0

    private static func masked(_ target: String) -> String {
        // 诊断打码：signInfo 等 query 值只留前 4 位
        guard let q = target.firstIndex(of: "?") else { return target }
        let head = String(target[..<q])
        let query = String(target[target.index(after: q)...])
        let pairs = query.split(separator: "&").map { pair -> String in
            let kv = pair.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { return String(pair) }
            return "\(kv[0])=\(kv[1].prefix(4))…"
        }
        return head + "?" + pairs.joined(separator: "&")
    }

    /// 组 SETUP 候选：轨道段在 query 前 / 无 query / SDP 绝对地址 /
    /// Content-Base 拼接；去重保序。
    private func buildSetupCandidates() -> [(String, String)] {
        let transport = "Transport: RTP/AVP/TCP;unicast;interleaved=0-1"
        var targets: [String] = []
        func add(_ t: String) {
            if !t.isEmpty, !targets.contains(t) { targets.append(t) }
        }
        let control = trackControl
        if control.hasPrefix("rtsp://") || control.hasPrefix("rtsps://") {
            add(control)
            // 绝对地址无 query 时补 signInfo
            if !control.contains("?"), let q = baseTarget.split(separator: "?", maxSplits: 1).last,
               baseTarget.contains("?") {
                add(control + "?" + q)
            }
        } else if !control.isEmpty {
            let parts = baseTarget.split(separator: "?", maxSplits: 1)
            let pathPart = String(parts[0])
            let queryPart = parts.count > 1 ? "?" + parts[1] : ""
            let sep = pathPart.hasSuffix("/") ? "" : "/"
            add(pathPart + sep + control + queryPart)   // 轨道在 query 前（首选）
            add(pathPart + sep + control)               // 不带 query
            if !contentBase.isEmpty {
                let cb = contentBase.hasSuffix("/") ? contentBase : contentBase + "/"
                add(cb + control + queryPart)
                add(cb + control)
            }
            if sessionControl.hasPrefix("rtsp") {
                let sc = sessionControl.hasSuffix("/") ? sessionControl : sessionControl + "/"
                add(sc + control + queryPart)
            }
        } else {
            add(baseTarget)
        }
        return targets.map { ($0, transport) }
    }

    private func sendSetup() {
        guard setupIndex < setupCandidates.count else {
            onDiag?("RTSP：SETUP 候选全失败（\(setupCandidates.count) 种 target 都被拒）")
            return
        }
        let cand = setupCandidates[setupIndex]
        onDiag?("RTSP：SETUP 候选 \(setupIndex + 1)/\(setupCandidates.count) 请求行 SETUP \(Self.masked(cand.target)) RTSP/1.0，\(cand.transport)")
        sendRequest(method: "SETUP", target: cand.target,
                    extraHeaders: [cand.transport])
    }

    init(url: URL) { self.url = url }

    func start() {
        guard let host = url.host else {
            onDiag?("RTSP：地址无主机名"); return
        }
        let port = UInt16(url.port ?? 554)
        let params: NWParameters = url.scheme == "rtsps" ? .tls : .tcp
        let conn = NWConnection(host: NWEndpoint.Host(host),
                                port: NWEndpoint.Port(rawValue: port) ?? 554,
                                using: params)
        connection = conn
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.onDiag?("RTSP：已连接 \(host):\(port)\(self.url.scheme == "rtsps" ? "（TLS）" : "")")
                self.sendRequest(method: "OPTIONS", target: self.baseTarget)
            case .failed(let error):
                self.onDiag?("RTSP：连接失败 \(error.localizedDescription)")
            case .waiting(let error):
                self.onDiag?("RTSP：等待连接 \(error.localizedDescription)")
            default: break
            }
        }
        conn.start(queue: queue)
        receiveLoop()
    }

    func stop() {
        stopped = true
        keepaliveTimer?.cancel()
        connection?.cancel()
        connection = nil
    }

    private var baseTarget: String {
        // 用 URLComponents 正确剥 userinfo，保留 path+query(signInfo)
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        comps?.user = nil
        comps?.password = nil
        return comps?.string ?? url.absoluteString
    }

    private var credentials: (user: String, password: String)? {
        guard let user = url.user, let password = url.password else { return nil }
        return (user.removingPercentEncoding ?? user,
                password.removingPercentEncoding ?? password)
    }

    private static func md5Hex(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    /// 按 RFC7616 组 Digest 头；无 challenge/无凭据返回 nil。
    private func digestHeader(method: String, uri: String) -> String? {
        guard let realm = digestRealm, let nonce = digestNonce,
              let cred = credentials else { return nil }
        digestNC += 1
        let nc = String(format: "%08x", digestNC)
        let cnonce = Self.md5Hex("\(Date().timeIntervalSince1970)-\(nonce)").prefix(16)
        let ha1 = Self.md5Hex("\(cred.user):\(realm):\(cred.password)")
        let ha2 = Self.md5Hex("\(method):\(uri)")
        let response: String
        var parts = ["Digest username=\"\(cred.user)\"",
                     "realm=\"\(realm)\"",
                     "nonce=\"\(nonce)\"",
                     "uri=\"\(uri)\""]
        if let qop = digestQop, qop.contains("auth") {
            response = Self.md5Hex("\(ha1):\(nonce):\(nc):\(cnonce):auth:\(ha2)")
            parts += ["qop=auth", "nc=\(nc)", "cnonce=\"\(cnonce)\""]
        } else {
            response = Self.md5Hex("\(ha1):\(nonce):\(ha2)")
        }
        parts.append("response=\"\(response)\"")
        if digestAlgorithm.uppercased() != "MD5" {
            parts.append("algorithm=\(digestAlgorithm)")
        }
        if let opaque = digestOpaque { parts.append("opaque=\"\(opaque)\"") }
        return parts.joined(separator: ", ")
    }

    /// 解析 401 的 WWW-Authenticate（Digest realm/nonce/qop/opaque/algorithm）。
    private func parseChallenge(_ header: String) -> String? {
        for line in header.components(separatedBy: "\r\n") {
            let lower = line.lowercased()
            guard lower.hasPrefix("www-authenticate:") else { continue }
            let value = String(line.dropFirst("www-authenticate:".count))
                .trimmingCharacters(in: .whitespaces)
            func field(_ name: String) -> String? {
                guard let r = value.range(of: "\(name)=",
                                          options: .caseInsensitive) else { return nil }
                var rest = String(value[r.upperBound...])
                if rest.hasPrefix("\"") {
                    rest = String(rest.dropFirst())
                    return rest.components(separatedBy: "\"").first
                }
                return rest.components(separatedBy: ",").first?
                    .trimmingCharacters(in: .whitespaces)
            }
            if value.lowercased().hasPrefix("digest") {
                digestRealm = field("realm")
                digestNonce = field("nonce")
                digestQop = field("qop")
                digestOpaque = field("opaque")
                digestAlgorithm = field("algorithm") ?? "MD5"
                digestNC = 0
                return "Digest realm=\(digestRealm ?? "?") qop=\(digestQop ?? "无") algorithm=\(digestAlgorithm)"
            }
            return value.components(separatedBy: " ").first
        }
        return nil
    }

    private func sendRequest(method: String, target: String,
                             extraHeaders: [String] = []) {
        lastRequest = (method, target, extraHeaders)
        cseq += 1
        var lines = ["\(method) \(target) RTSP/1.0",
                     "CSeq: \(cseq)",
                     "User-Agent: XiaozhiLock"]
        if let digest = digestHeader(method: method, uri: target) {
            lines.append("Authorization: \(digest)")
        } else if let cred = credentials {
            let basic = Data("\(cred.user):\(cred.password)".utf8).base64EncodedString()
            lines.append("Authorization: Basic \(basic)")
        }
        if !sessionID.isEmpty { lines.append("Session: \(sessionID)") }
        lines += extraHeaders
        let text = lines.joined(separator: "\r\n") + "\r\n\r\n"
        connection?.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
    }

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
            [weak self] data, _, isComplete, error in
            guard let self, !self.stopped else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                self.processBuffer()
            }
            if isComplete || error != nil {
                self.onDiag?("RTSP：连接关闭（RTP 包 \(self.rtpPackets)，出帧 \(self.framesOut)）")
                return
            }
            self.receiveLoop()
        }
    }

    private func processBuffer() {
        while true {
            guard !buffer.isEmpty else { return }
            if buffer[buffer.startIndex] == 0x24 {  // '$' interleaved RTP
                guard buffer.count >= 4 else { return }
                let len = (Int(buffer[buffer.startIndex + 2]) << 8)
                    | Int(buffer[buffer.startIndex + 3])
                guard buffer.count >= 4 + len else { return }
                let channel = buffer[buffer.startIndex + 1]
                let payload = buffer.subdata(in: (buffer.startIndex + 4)..<(buffer.startIndex + 4 + len))
                buffer.removeFirst(4 + len)
                if channel == 0 { handleRTP(payload) }
                continue
            }
            // RTSP 响应：找 header 结束
            guard let headerEnd = findHeaderEnd() else { return }
            let headerData = buffer.subdata(in: buffer.startIndex..<headerEnd)
            let header = String(data: headerData, encoding: .utf8) ?? ""
            var contentLength = 0
            for line in header.components(separatedBy: "\r\n") {
                let lower = line.lowercased()
                if lower.hasPrefix("content-length:") {
                    contentLength = Int(line.dropFirst(15)
                        .trimmingCharacters(in: .whitespaces)) ?? 0
                }
                if lower.hasPrefix("session:") {
                    sessionID = line.dropFirst(8)
                        .trimmingCharacters(in: .whitespaces)
                        .components(separatedBy: ";").first ?? ""
                }
            }
            guard buffer.count >= (headerEnd - buffer.startIndex) + contentLength else { return }
            let bodyStart = headerEnd
            let body = buffer.subdata(in: bodyStart..<(bodyStart + contentLength))
            buffer.removeFirst((headerEnd - buffer.startIndex) + contentLength)
            handleResponse(header: header, body: body)
        }
    }

    private func findHeaderEnd() -> Int? {
        let bytes = [UInt8](buffer)
        guard bytes.count >= 4 else { return nil }
        for i in 0...(bytes.count - 4) {
            if bytes[i] == 13, bytes[i + 1] == 10, bytes[i + 2] == 13, bytes[i + 3] == 10 {
                return buffer.startIndex + i + 4
            }
        }
        return nil
    }

    private func handleResponse(header: String, body: Data) {
        let statusLine = header.components(separatedBy: "\r\n").first ?? ""
        let ok = statusLine.contains(" 200")
        if statusLine.contains(" 401") {
            let challenge = parseChallenge(header)
            let credNote = credentials.map { "URL 带 userinfo（用户 \($0.user)，密码打码）" }
                ?? "URL 无 userinfo"
            if challenge != nil, credentials != nil,
               !authRetriedSteps.contains(step), let last = lastRequest {
                authRetriedSteps.insert(step)
                onDiag?("RTSP：401 challenge=\(challenge ?? "?")，\(credNote)，Digest 重试 \(last.method)")
                sendRequest(method: last.method, target: last.target,
                            extraHeaders: last.headers)
            } else {
                onDiag?("RTSP：401 鉴权失败 challenge=\(challenge ?? "无")，\(credNote)\(authRetriedSteps.contains(step) ? "，Digest 已重试仍 401" : "")")
            }
            return
        }
        switch step {
        case 0:
            step = 1
            sendRequest(method: "DESCRIBE", target: baseTarget,
                        extraHeaders: ["Accept: application/sdp"])
        case 1:
            guard ok else {
                onDiag?("RTSP：DESCRIBE 失败 \(statusLine)"); return
            }
            for line in header.components(separatedBy: "\r\n") {
                let lower = line.lowercased()
                if lower.hasPrefix("content-base:") || lower.hasPrefix("content-location:") {
                    contentBase = String(line.dropFirst(line.firstIndex(of: ":")!
                        .utf16Offset(in: line) + 1))
                        .trimmingCharacters(in: .whitespaces)
                }
            }
            parseSDP(String(data: body, encoding: .utf8) ?? "")
            step = 2
            setupCandidates = buildSetupCandidates()
            setupIndex = 0
            sendSetup()
        case 2:
            guard ok else {
                onDiag?("RTSP：SETUP 候选 \(setupIndex + 1) 失败 \(statusLine)")
                setupIndex += 1
                if setupIndex < setupCandidates.count {
                    authRetriedSteps.remove(2)
                    sendSetup()
                } else {
                    onDiag?("RTSP：SETUP 全部候选失败，看上面 SDP 摘要与请求行")
                }
                return
            }
            onDiag?("RTSP：SETUP 成功（候选 \(setupIndex + 1)），Session=\(sessionID.isEmpty ? "无" : "有")")
            step = 3
            sendRequest(method: "PLAY", target: baseTarget,
                        extraHeaders: ["Range: npt=0.000-"])
        case 3:
            guard ok else {
                onDiag?("RTSP：PLAY 失败 \(statusLine)"); return
            }
            step = 4
            onDiag?("RTSP：PLAY 成功，收 RTP 中（视频 PT=\(videoPayloadType)，SPS/PPS \(sdpSPS != nil ? "SDP 已带" : "等流内")）")
            startKeepalive()
        default:
            break  // keepalive 响应忽略
        }
    }

    private func parseSDP(_ sdp: String) {
        var inVideo = false
        var summary: [String] = []
        for rawLine in sdp.components(separatedBy: "\r\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("m=") {
                inVideo = line.hasPrefix("m=video")
                summary.append(line)
                if inVideo {
                    let parts = line.split(separator: " ")
                    if parts.count >= 4, let pt = UInt8(parts[3]) {
                        videoPayloadType = pt
                    }
                }
                continue
            }
            if line.hasPrefix("a=control:") {
                let value = String(line.dropFirst(10))
                summary.append("a=control:\(Self.masked(value))\(inVideo ? "(video)" : "(session)")")
                if inVideo { trackControl = value } else { sessionControl = value }
                continue
            }
            guard inVideo else { continue }
            if line.contains("sprop-parameter-sets=") {
                let value = line.components(separatedBy: "sprop-parameter-sets=")
                    .last?.components(separatedBy: ";").first ?? ""
                let sets = value.split(separator: ",")
                if sets.count >= 2 {
                    sdpSPS = Data(base64Encoded: String(sets[0]))
                    sdpPPS = Data(base64Encoded: String(sets[1]))
                }
            }
        }
        onDiag?("RTSP：SDP 摘要 \(summary.joined(separator: " | "))，Content-Base=\(contentBase.isEmpty ? "无" : Self.masked(contentBase))")
    }

    private func startKeepalive() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 25, repeating: 25)
        timer.setEventHandler { [weak self] in
            guard let self, !self.stopped else { return }
            self.sendRequest(method: "OPTIONS", target: self.baseTarget)
        }
        timer.resume()
        keepaliveTimer = timer
    }

    private func handleRTP(_ packet: Data) {
        guard packet.count >= 12 else { return }
        let b = [UInt8](packet)
        let cc = Int(b[0] & 0x0f)
        let hasExtension = b[0] & 0x10 != 0
        let marker = b[1] & 0x80 != 0
        let pt = b[1] & 0x7f
        guard pt == videoPayloadType else { return }
        let timestamp = (UInt32(b[4]) << 24) | (UInt32(b[5]) << 16)
            | (UInt32(b[6]) << 8) | UInt32(b[7])
        var offset = 12 + cc * 4
        if hasExtension, packet.count >= offset + 4 {
            let extLen = (Int(b[offset + 2]) << 8) | Int(b[offset + 3])
            offset += 4 + extLen * 4
        }
        guard offset < packet.count else { return }
        rtpPackets += 1
        if firstTimestamp == nil { firstTimestamp = timestamp }
        if auTimestamp != timestamp {
            flushAU()
            auTimestamp = timestamp
        }
        let payload = packet.subdata(in: offset..<packet.count)
        appendNALPayload(payload)
        if marker { flushAU(); auTimestamp = nil }
    }

    private func appendAnnexB(_ nal: Data) {
        auBuffer.append(contentsOf: [0, 0, 0, 1])
        auBuffer.append(nal)
    }

    private func appendNALPayload(_ payload: Data) {
        guard let first = payload.first else { return }
        switch first & 0x1f {
        case 1...23:
            appendAnnexB(payload)
        case 24:  // STAP-A
            var i = 1
            let bytes = [UInt8](payload)
            while i + 2 <= bytes.count {
                let size = (Int(bytes[i]) << 8) | Int(bytes[i + 1])
                i += 2
                guard size > 0, i + size <= bytes.count else { break }
                appendAnnexB(Data(bytes[i..<(i + size)]))
                i += size
            }
        case 28:  // FU-A
            guard payload.count >= 2 else { return }
            let fuHeader = payload[payload.startIndex + 1]
            let start = fuHeader & 0x80 != 0
            let end = fuHeader & 0x40 != 0
            if start {
                fuBuffer = Data([(first & 0xe0) | (fuHeader & 0x1f)])
            }
            fuBuffer.append(payload.subdata(in: (payload.startIndex + 2)..<payload.endIndex))
            if end {
                appendAnnexB(fuBuffer)
                fuBuffer = Data()
            }
        default:
            break
        }
    }

    private func flushAU() {
        guard !auBuffer.isEmpty, let ts = auTimestamp,
              let first = firstTimestamp else { auBuffer = Data(); return }
        var frame = auBuffer
        auBuffer = Data()
        // 关键帧前补 SDP 的 SPS/PPS（流内已带则解复用器会覆盖，无害）
        let isKey = frame.range(of: Data([0, 0, 0, 1, 0x65])) != nil
            || frame.range(of: Data([0, 0, 0, 1, 0x41])) != nil
        if isKey, let sps = sdpSPS, let pps = sdpPPS,
           frame.range(of: Data([0, 0, 0, 1, 0x67])) == nil {
            var withParams = Data([0, 0, 0, 1]); withParams.append(sps)
            withParams.append(contentsOf: [0, 0, 0, 1]); withParams.append(pps)
            withParams.append(frame)
            frame = withParams
        }
        let pts = Double(Int64(ts) - Int64(first)) / 90000.0
        framesOut += 1
        if framesOut == 1 {
            onDiag?("RTSP：首帧已重组（RTP 包 \(rtpPackets)）")
        }
        onAnnexB?(frame, max(pts, 0))
    }
}
