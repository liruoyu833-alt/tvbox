import Foundation
import AVFoundation
import CoreMedia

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
