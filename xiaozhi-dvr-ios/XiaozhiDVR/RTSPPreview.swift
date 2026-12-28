import SwiftUI
import Network
import AVFoundation
import VideoToolbox
import CoreImage

/// 实时画面：RTSP over TCP（interleaved）+ RTP H264 解包 + 硬解显示。
/// 与车机版 RtspPreview 同一条流：rtsp://192.168.42.1:554/liveRTSP/av4
struct RTSPPreviewView: UIViewRepresentable {
    @Binding var status: String

    func makeUIView(context: Context) -> PreviewUIView {
        let v = PreviewUIView()
        v.onStatus = { s in DispatchQueue.main.async { status = s } }
        v.start()
        return v
    }
    func updateUIView(_ uiView: PreviewUIView, context: Context) {}
    static func dismantleUIView(_ uiView: PreviewUIView, coordinator: ()) {
        uiView.stop()
    }
}

final class PreviewUIView: UIView {
    var onStatus: ((String) -> Void)?
    private let displayLayer = AVSampleBufferDisplayLayer()
    private let diagLabel = UILabel()
    private var bytesReceived = 0
    private var rtpPackets = 0
    private var conn: NWConnection?
    private var buffer = Data()
    private var cseq = 0
    private var session = ""
    private var trackURL = "rtsp://192.168.42.1:554/liveRTSP/av4/track1"
    private var stage = 0 // 0 OPTIONS 1 DESCRIBE 2 SETUP 3 PLAY 4 streaming
    private var sps: Data?
    private var pps: Data?
    private var formatDesc: CMVideoFormatDescription?
    private var fuBuffer = Data()
    private var auNals: [Data] = []
    private var lastTimestamp: UInt32 = 0
    private var frameCount = 0
    private var stopped = false
    private var vtSession: VTDecompressionSession?
    private let ciContext = CIContext()
    private var decodedFrames = 0
    private var sawIDR = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        displayLayer.videoGravity = .resizeAspect
        var tb: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(), timebaseOut: &tb)
        if let tb {
            CMTimebaseSetRate(tb, rate: 1.0)
            displayLayer.controlTimebase = tb
        }
        layer.addSublayer(displayLayer)
        diagLabel.textColor = .white
        diagLabel.font = .systemFont(ofSize: 13)
        diagLabel.numberOfLines = 3
        diagLabel.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        diagLabel.text = "实时画面连接中…"
        addSubview(diagLabel)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        displayLayer.frame = bounds
        diagLabel.frame = CGRect(x: 10, y: bounds.height - 64,
                                 width: bounds.width - 20, height: 54)
    }

    func start() {
        stopped = false
        onStatus?("实时画面连接中…")
        let c = NWConnection(host: "192.168.42.1", port: 554, using: .tcp)
        conn = c
        c.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.send("OPTIONS rtsp://192.168.42.1:554/liveRTSP/av4 RTSP/1.0\r\n")
                self.receive()
            case .failed, .cancelled:
                if !self.stopped { self.onStatus?("实时画面连接失败，确认手机连了记录仪热点") }
            default: break
            }
        }
        c.start(queue: .global(qos: .userInitiated))
    }

    func stop() {
        stopped = true
        conn?.cancel()
        conn = nil
    }

    private func send(_ head: String, extra: String = "") {
        cseq += 1
        var req = head + "CSeq: \(cseq)\r\nUser-Agent: XiaozhiDVR\r\n" + extra + "\r\n"
        if !session.isEmpty { req = head + "CSeq: \(cseq)\r\nSession: \(session)\r\nUser-Agent: XiaozhiDVR\r\n" + extra + "\r\n" }
        conn?.send(content: Data(req.utf8), completion: .contentProcessed { _ in })
    }

    private func receive() {
        conn?.receive(minimumIncompleteLength: 1, maximumLength: 262144) { [weak self] data, _, isComplete, _ in
            guard let self, !self.stopped else { return }
            if let data, !data.isEmpty {
                self.bytesReceived += data.count
                self.buffer.append(data)
                self.process()
            }
            if !isComplete { self.receive() }
        }
    }

    private func process() {
        while true {
            if buffer.isEmpty { return }
            if buffer[buffer.startIndex] == 0x24 { // '$' interleaved RTP
                guard buffer.count >= 4 else { return }
                let len = Int(buffer[buffer.startIndex + 2]) << 8 | Int(buffer[buffer.startIndex + 3])
                guard buffer.count >= 4 + len else { return }
                let channel = buffer[buffer.startIndex + 1]
                let payload = Data(buffer[(buffer.startIndex + 4)..<(buffer.startIndex + 4 + len)])
                buffer.removeFirst(4 + len)
                if channel == 0 { handleRTP(payload) }
            } else {
                // RTSP response: headers end with \r\n\r\n, body by Content-Length
                guard let headEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                    if buffer.count > 65536 { buffer.removeAll() }
                    return
                }
                let head = String(decoding: buffer[..<headEnd.lowerBound], as: UTF8.self)
                var bodyLen = 0
                for line in head.split(separator: "\r\n") {
                    if line.lowercased().hasPrefix("content-length:") {
                        bodyLen = Int(line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "0") ?? 0
                    }
                    if line.lowercased().hasPrefix("session:") {
                        session = String(line.split(separator: ":").dropFirst().joined(separator: ":"))
                            .split(separator: ";").first?.trimmingCharacters(in: .whitespaces) ?? ""
                    }
                }
                let total = headEnd.upperBound - buffer.startIndex + bodyLen
                guard buffer.count >= total else { return }
                let body = Data(buffer[headEnd.upperBound..<(buffer.startIndex + total)])
                buffer.removeFirst(total)
                handleResponse(head: head, body: body)
            }
        }
    }

    private func handleResponse(head: String, body: Data) {
        diag(String(head.prefix(40)).replacingOccurrences(of: "\r\n", with: " "))
        switch stage {
        case 0:
            stage = 1
            send("DESCRIBE rtsp://192.168.42.1:554/liveRTSP/av4 RTSP/1.0\r\n",
                 extra: "Accept: application/sdp\r\n")
        case 1:
            let sdp = String(decoding: body, as: UTF8.self)
            parseSDP(sdp)
            stage = 2
            send("SETUP \(trackURL) RTSP/1.0\r\n",
                 extra: "Transport: RTP/AVP/TCP;unicast;interleaved=0-1\r\n")
        case 2:
            stage = 3
            send("PLAY rtsp://192.168.42.1:554/liveRTSP/av4 RTSP/1.0\r\n",
                 extra: "Range: npt=0.000-\r\n")
        case 3:
            stage = 4
            onStatus?("实时画面已连接，等待画面…")
            diag("PLAY已发")
        default: break
        }
    }

    private func parseSDP(_ sdp: String) {
        for line in sdp.split(separator: "\n") {
            let l = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if l.hasPrefix("a=control:") {
                let v = String(l.dropFirst("a=control:".count))
                if v.hasPrefix("rtsp://") { trackURL = v }
                else if v != "*" {
                    trackURL = "rtsp://192.168.42.1:554/liveRTSP/av4/" + v
                }
            }
            if let r = l.range(of: "sprop-parameter-sets=") {
                let rest = l[r.upperBound...].split(separator: ";").first ?? ""
                let parts = rest.split(separator: ",")
                if parts.count >= 2 {
                    sps = Data(base64Encoded: String(parts[0]))
                    pps = Data(base64Encoded: String(parts[1]))
                    makeFormat()
                }
            }
        }
    }

    private func makeFormat() {
        guard let sps, let pps else { return }
        var desc: CMVideoFormatDescription?
        let status = sps.withUnsafeBytes { spsPtr in
            pps.withUnsafeBytes { ppsPtr in
                let ptrs: [UnsafePointer<UInt8>] = [
                    spsPtr.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    ppsPtr.baseAddress!.assumingMemoryBound(to: UInt8.self)]
                let sizes = [sps.count, pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2,
                    parameterSetPointers: ptrs, parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4, formatDescriptionOut: &desc)
            }
        }
        if status == noErr { formatDesc = desc }
    }

    private func diag(_ extra: String = "") {
        let text = "阶段\(stage) 收到\(bytesReceived / 1024)KB RTP包\(rtpPackets) 帧\(frameCount) \(extra)"
        DispatchQueue.main.async { [weak self] in self?.diagLabel.text = text }
    }

    private func handleRTP(_ pkt: Data) {
        rtpPackets += 1
        if rtpPackets % 30 == 0 { diag() }
        guard pkt.count > 12 else { return }
        let cc = Int(pkt[pkt.startIndex] & 0x0F)
        let marker = pkt[pkt.startIndex + 1] & 0x80 != 0
        let ts = UInt32(pkt[pkt.startIndex + 4]) << 24 | UInt32(pkt[pkt.startIndex + 5]) << 16
            | UInt32(pkt[pkt.startIndex + 6]) << 8 | UInt32(pkt[pkt.startIndex + 7])
        var off = 12 + cc * 4
        if pkt[pkt.startIndex] & 0x10 != 0 { // extension
            guard pkt.count > off + 4 else { return }
            let extLen = Int(pkt[pkt.startIndex + off + 2]) << 8 | Int(pkt[pkt.startIndex + off + 3])
            off += 4 + extLen * 4
        }
        guard pkt.count > off else { return }
        if ts != lastTimestamp, !auNals.isEmpty {
            enqueueAU()
        }
        lastTimestamp = ts
        let payload = Data(pkt[(pkt.startIndex + off)...])
        let nalType = payload[payload.startIndex] & 0x1F
        switch nalType {
        case 1...23:
            auNals.append(payload)
        case 24: // STAP-A
            var i = 1
            while i + 2 <= payload.count {
                let n = Int(payload[payload.startIndex + i]) << 8 | Int(payload[payload.startIndex + i + 1])
                i += 2
                guard i + n <= payload.count else { break }
                auNals.append(Data(payload[(payload.startIndex + i)..<(payload.startIndex + i + n)]))
                i += n
            }
        case 28: // FU-A
            guard payload.count > 2 else { return }
            let fuHeader = payload[payload.startIndex + 1]
            let start = fuHeader & 0x80 != 0
            let end = fuHeader & 0x40 != 0
            if start {
                fuBuffer = Data([(payload[payload.startIndex] & 0xE0) | (fuHeader & 0x1F)])
            }
            fuBuffer.append(payload[(payload.startIndex + 2)...])
            if end {
                auNals.append(fuBuffer)
                fuBuffer = Data()
            }
        default: break
        }
        if marker, !auNals.isEmpty { enqueueAU() }
    }

    private func enqueueAU() {
        defer { auNals = [] }
        // SPS/PPS may arrive in-band
        for nal in auNals where !nal.isEmpty {
            let t = nal[nal.startIndex] & 0x1F
            if t == 7 { sps = nal }
            if t == 8 { pps = nal }
        }
        if formatDesc == nil { makeFormat() }
        guard let formatDesc else { return }
        if frameCount < 3 {
            let desc = auNals.map {
                "\($0.isEmpty ? -1 : Int($0[$0.startIndex] & 0x1F)):\($0.count)"
            }.joined(separator: ",")
            diag("NAL \(desc)")
        }
        var avcc = Data()
        if hasIDR, let sps, let pps {
            for nal in [sps, pps] {
                var len = UInt32(nal.count).bigEndian
                withUnsafeBytes(of: &len) { avcc.append(contentsOf: $0) }
                avcc.append(nal)
            }
        }
        for nal in auNals where !nal.isEmpty {
            let t = nal[nal.startIndex] & 0x1F
            if t == 7 || t == 8 || t == 9 { continue }
            var len = UInt32(nal.count).bigEndian
            withUnsafeBytes(of: &len) { avcc.append(contentsOf: $0) }
            avcc.append(nal)
        }
        guard !avcc.isEmpty else { return }
        let hasIDR = auNals.contains { !$0.isEmpty && ($0[$0.startIndex] & 0x1F) == 5 }
        if hasIDR { sawIDR = true }
        guard sawIDR else { diag("等待关键帧…"); return }
        var block: CMBlockBuffer?
        let dataCopy = avcc
        let st = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil,
            blockLength: dataCopy.count, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: dataCopy.count,
            flags: 0, blockBufferOut: &block)
        guard st == noErr, let block else { return }
        dataCopy.withUnsafeBytes { ptr in
            _ = CMBlockBufferReplaceDataBytes(
                with: ptr.baseAddress!, blockBuffer: block,
                offsetIntoDestination: 0, dataLength: dataCopy.count)
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(value: Int64(frameCount), timescale: 30),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        let st2 = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: block,
            formatDescription: formatDesc, sampleCount: 1,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: [dataCopy.count],
            sampleBufferOut: &sample)
        guard st2 == noErr, let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        frameCount += 1
        if frameCount == 1 { onStatus?("实时画面播放中") }
        decode(sample)
    }

    private func decode(_ sample: CMSampleBuffer) {
        if vtSession == nil, let formatDesc {
            var session: VTDecompressionSession?
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            let st = VTDecompressionSessionCreate(
                allocator: kCFAllocatorDefault, formatDescription: formatDesc,
                decoderSpecification: nil,
                imageBufferAttributes: attrs as CFDictionary,
                outputCallback: nil, decompressionSessionOut: &session)
            if st == noErr { vtSession = session } else { diag("VT创建失败\(st)") }
        }
        guard let vtSession else { return }
        VTDecompressionSessionDecodeFrame(
            vtSession, sampleBuffer: sample, flags: [],
            infoFlagsOut: nil) { [weak self] status, _, imageBuffer, _, _ in
            guard let self, status == noErr, let imageBuffer else {
                if status != noErr {
                    self?.diag("解码失败\(status)，等下一关键帧")
                    self?.sawIDR = false
                    if let s = self?.vtSession {
                        VTDecompressionSessionInvalidate(s)
                    }
                    self?.vtSession = nil
                }
                return
            }
            self.decodedFrames += 1
            let ci = CIImage(cvPixelBuffer: imageBuffer)
            guard let cg = self.ciContext.createCGImage(ci, from: ci.extent)
            else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.layer.contents = cg
                self.layer.contentsGravity = .resizeAspect
                if self.decodedFrames % 30 == 0 {
                    self.diag("已解码\(self.decodedFrames)")
                }
            }
        }
    }
}
