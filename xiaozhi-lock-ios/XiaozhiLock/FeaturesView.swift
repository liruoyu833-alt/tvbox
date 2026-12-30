import SwiftUI
import UIKit
import AVKit
import Photos
import CoreMedia
import VideoToolbox

// MARK: - 记录页（相册 / 日志 / 通知，对齐智能生活）

struct RecordsView: View {
    @EnvironmentObject var model: AppModel
    @State private var tab = 0
    @State private var logTab = 1

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("记录", selection: $tab) {
                    Text("相册").tag(0)
                    Text("日志").tag(1)
                    Text("通知").tag(2)
                }
                .pickerStyle(.segmented)
                .padding()
                ScrollView {
                    VStack(spacing: 12) {
                        switch tab {
                        case 0: albumSection
                        case 1: logSection
                        default: alarmSection
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom)
                }
            }
            .themedBackground()
            .navigationTitle("相册 / 日志")
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                Button {
                    Task { await reload() }
                } label: {
                    if model.featureBusy { ProgressView() }
                    else { Image(systemName: "arrow.clockwise") }
                }
            }
            .task { if model.hasCredentials { await reload() } }
            .onChange(of: tab) { _, _ in Task { await reload() } }
        }
    }

    private func reload() async {
        switch tab {
        case 0: await model.loadAlbums()
        case 1: await model.refreshHome()
        default: await model.loadAlarms()
        }
    }

    private var albumSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !model.albumMessage.isEmpty {
                Text(model.albumMessage).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(model.albumItems) { item in
                NavigationLink {
                    AlbumDetailView(item: item)
                } label: {
                    HStack(spacing: 12) {
                        AlbumCoverView(item: item)
                            .frame(width: 84, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.typeName).font(.subheadline.bold())
                                .foregroundStyle(.primary)
                            Text(item.timeText).font(.caption)
                                .foregroundStyle(.secondary)
                            if !item.mediaPath.isEmpty {
                                Label("有视频，点开播放\(item.mediaSource.isEmpty ? "" : "（\(item.mediaSource)）")", systemImage: "play.circle.fill")
                                    .font(.caption2).foregroundStyle(.orange)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .glassCard(corner: 16)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var logSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("日志", selection: $logTab) {
                Text("告警消息").tag(0)
                Text("开门记录").tag(1)
            }
            .pickerStyle(.segmented)
            .onChange(of: logTab) { _, newValue in
                Task {
                    if newValue == 0 { await model.loadAlarms() }
                    else { await model.refreshHome() }
                }
            }
            if logTab == 0 {
                if model.alarmEntries.isEmpty {
                    Text(model.alarmMessage.isEmpty
                         ? "暂无告警/门铃事件，或还没刷新成功"
                         : model.alarmMessage)
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(model.alarmEntries) { entry in
                        HStack(spacing: 10) {
                            Image(systemName: "bell.fill").foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title).font(.subheadline.bold())
                                if !entry.detail.isEmpty {
                                    Text(entry.detail).font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text(entry.timeText).foregroundStyle(.secondary)
                                .font(.caption)
                        }
                        .padding(10)
                        .glassCard(corner: 14)
                    }
                }
            } else if model.openLogs.isEmpty {
                Text("暂无记录，或还没刷新成功").font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(model.openLogs) { log in
                    HStack(spacing: 10) {
                        Label(log.kindText,
                              systemImage: log.kind == .lock ? "lock.fill" : "lock.open.fill")
                            .font(.caption.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(log.kind == .lock ? Color.green : Color.orange,
                                        in: Capsule())
                        Text(log.title)
                        Spacer()
                        Text(log.timeText).foregroundStyle(.secondary).font(.subheadline)
                    }
                    .padding(10)
                    .glassCard(corner: 14)
                }
            }
        }
    }

    private var alarmSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !model.alarmMessage.isEmpty {
                Text(model.alarmMessage).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(model.alarmEntries) { entry in
                NavigationLink {
                    if !entry.mediaURL.isEmpty || !entry.fileURL.isEmpty {
                        AlbumDetailView(item: AlbumItem(
                            eventType: -1, typeName: entry.title,
                            timeText: entry.timeText, timestamp: entry.timestamp,
                            fileURL: entry.fileURL, fileKey: entry.fileKey,
                            mediaPath: entry.mediaURL, mediaKey: entry.mediaKey,
                            mediaSource: "告警记录"))
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(entry.title, systemImage: "bell.fill")
                                .font(.title3.bold())
                            Text("时间：\(entry.timeText)")
                            if !entry.detail.isEmpty {
                                Text("详情：\(entry.detail)").foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .themedBackground()
                        .navigationTitle("通知详情")
                        .toolbarBackground(.hidden, for: .navigationBar)
                        .navigationBarTitleDisplayMode(.inline)
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "bell.fill").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title).font(.subheadline.bold())
                                .foregroundStyle(.primary)
                            Text(entry.timeText).font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .glassCard(corner: 16)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// 方向修正（第九版）：第八版转 180° 后详情图人横躺、头朝东，
/// 再逆时针 90° 才站正，即相对原图顺时针 90°（angle 默认 90，接口
/// angle 字段优先）。旋转烘焙进像素，宽高互换后布局自然，不靠
/// rotationEffect 硬转（会溢出/裁切）。
extension UIImage {
    func rotatedClockwise(degrees: Int) -> UIImage {
        let deg = ((degrees % 360) + 360) % 360
        guard deg != 0 else { return self }
        let rad = CGFloat(deg) * .pi / 180
        let swap = deg == 90 || deg == 270
        let newSize = swap ? CGSize(width: size.height, height: size.width) : size
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { ctx in
            ctx.cgContext.translateBy(x: newSize.width / 2, y: newSize.height / 2)
            ctx.cgContext.rotate(by: rad)
            draw(in: CGRect(x: -size.width / 2, y: -size.height / 2,
                            width: size.width, height: size.height))
        }
    }
}

/// 相册封面：先直读，失败再用 fileKey 做 AES-128-ECB 解密（涂鸦封面图加密惯例）。
struct AlbumCoverView: View {
    let item: AlbumItem
    @State private var image: UIImage? = nil
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if failed {
                VStack(spacing: 3) {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                    Text("封面解不开").font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard image == nil, !item.fileURL.isEmpty,
              let url = URL(string: item.fileURL) else { failed = true; return }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else {
            failed = true; return
        }
        if let img = UIImage(data: data) {
            image = img.rotatedClockwise(degrees: item.angle); return
        }
        // 官方格式 AES/CBC：4 占位+16 IV+44 占位+密文（第七版修正）
        if let plain = TuyaClient.decryptAlbumCover(data: data, fileKey: item.fileKey),
           let img = UIImage(data: plain) {
            image = img.rotatedClockwise(degrees: item.angle); return
        }
        failed = true
    }
}

/// 相册事件详情（第九版）：大图 + 事件视频解密播放。
/// albums-media 字段（官方文档）：fileUrl/fileKey 封面图，mediaPath/mediaKey
/// 事件视频，mediaBucket 仓库；影像 AES/CBC 文件头格式同封面解密。
struct AlbumDetailView: View {
    @EnvironmentObject var model: AppModel
    let item: AlbumItem
    @State private var image: UIImage? = nil
    @State private var player: AVPlayer? = nil
    @State private var note = ""
    @State private var loadingVideo = false
    @State private var videoFile: URL? = nil
    @State private var saving = false
    @State private var diag = ""
    @State private var mjpegFrames: [UIImage] = []
    @State private var mjpegIndex = 0
    @State private var mjpegTask: Task<Void, Never>? = nil
    @State private var frameFPS = 10

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !mjpegFrames.isEmpty {
                    Image(uiImage: mjpegFrames[mjpegIndex % mjpegFrames.count])
                        .resizable().scaledToFit()
                        .aspectRatio(9.0 / 16.0, contentMode: .fit)
                        .frame(maxWidth: 360).frame(maxWidth: .infinity)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .onDisappear { mjpegTask?.cancel() }
                } else if let player {
                    // 原视频横躺：竖屏容器内旋转 90° 完整显示不裁切
                    GeometryReader { geo in
                        VideoPlayer(player: player)
                            .frame(width: geo.size.height, height: geo.size.width)
                            .rotationEffect(.degrees(Double(item.angle)))
                            .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    }
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .frame(maxWidth: 360)
                    .frame(maxWidth: .infinity)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .onAppear { player.play() }
                    .onDisappear { player.pause() }
                } else if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                } else {
                    ZStack {
                        Color.black.opacity(0.25)
                        ProgressView()
                    }
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.typeName).font(.headline)
                    Text(item.timeText).font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if !item.mediaPath.isEmpty {
                    Button {
                        Task { await loadVideo() }
                    } label: {
                        Label(loadingVideo ? "视频解密中…" : "播放事件视频",
                              systemImage: "play.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(loadingVideo)
                }
                HStack(spacing: 10) {
                    if videoFile != nil || !mjpegFrames.isEmpty {
                        Button {
                            Task { await saveVideoToPhotos() }
                        } label: {
                            Label("保存视频到相册", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity).padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                        .disabled(saving)
                    }
                    if image != nil {
                        Button {
                            saveImageToPhotos()
                        } label: {
                            Label("保存封面图", systemImage: "photo")
                                .frame(maxWidth: .infinity).padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                        .disabled(saving)
                    }
                }
                if !note.isEmpty {
                    Text(note).font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !diag.isEmpty {
                    DisclosureGroup("诊断详情") {
                        Text(diag).font(.caption.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.font(.footnote)
                }
            }
            .padding()
        }
        .themedBackground()
        .navigationTitle("事件详情")
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadImage() }
    }

    private func loadImage() async {
        guard image == nil, !item.fileURL.isEmpty,
              let url = URL(string: item.fileURL),
              let (data, _) = try? await URLSession.shared.data(from: url)
        else { return }
        if let img = UIImage(data: data) {
            image = img.rotatedClockwise(degrees: item.angle); return
        }
        if let plain = TuyaClient.decryptAlbumCover(data: data, fileKey: item.fileKey),
           let img = UIImage(data: plain) {
            image = img.rotatedClockwise(degrees: item.angle)
        }
    }

    /// 第二十二版：裸 mediaPath 无签名直下 COS 必 403（已实测）。
    /// 官方方式：door-lock/media/url 换签名 media_url 再下载解密；
    /// .mjpeg 解密后逐帧播放，保存时转码 mp4。
    private func loadVideo() async {
        loadingVideo = true; defer { loadingVideo = false }
        note = "正在获取签名视频地址…"; diag = ""
        var cur = item
        if let fresh = await model.refreshAlbumVideo(for: item) { cur = fresh }
        // 第二十八版：全字段打码诊断 + 未用密钥/localKey 候选
        let keyDiag = await model.mediaKeyDiagnostics(for: cur)
        let extraKeys = cur.extraKeys + keyDiag.extraKeys
        let signed = await model.signedAlbumVideoURL(for: cur)
        guard let url = signed.url else {
            note = "事件视频暂时播不了：官方签名地址没拿到，封面可正常看和保存。"
            diag = signed.diag
            if !cur.fieldDiag.isEmpty { diag += "\n" + cur.fieldDiag }
            if !keyDiag.diag.isEmpty { diag += "\n" + keyDiag.diag }
            return
        }
        diag = signed.diag
        if !cur.fieldDiag.isEmpty { diag += "\n" + cur.fieldDiag }
        if !keyDiag.diag.isEmpty { diag += "\n" + keyDiag.diag }
        guard let (data, response) = try? await URLSession.shared.data(from: url) else {
            note = "事件视频下载失败（网络错误）。"; return
        }
        let http = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard http == 200, data.count > 1024 else {
            note = "事件视频下载失败（HTTP \(http)）。"
            diag += "\n下载 \(data.count) 字节：\(Self.maskedSnippet(data))"
            return
        }
        // 第三十三版修闪退：全部探针移后台线程（此前主线程同步跑数千组合，
        // 加上深挖 limit 溢出，点播放即闪退/被系统杀）。诊断照常保留。
        note = "正在解密事件视频…"
        let mediaKey = cur.mediaKey, fileKey = cur.fileKey
        let seeds: [(name: String, value: String)] = [
            ("file_id", cur.fileID),
            ("upload_s", String(Int(cur.timestamp))),
            ("upload_ms", String(Int(cur.timestamp * 1000))),
            ("device_id", model.deviceID)]
        let probe = await Task.detached(priority: .userInitiated) {
            () -> (diag: String, candidates: [(name: String, plain: Data)]) in
            var d = ""
            // 第三十四版：子头明文组装先跑（P 帧已见明文 SEI/slice），
            // 命中就跳过数千组合的重探针。
            let sub = TuyaClient.mediaSubheaderPlainParse(
                data: data, mediaKey: mediaKey, fileKey: fileKey,
                extraKeys: extraKeys)
            d += "\n" + sub.diag
            var cands: [(name: String, plain: Data)] = []
            if let plain = sub.plain {
                cands.append((name: sub.how, plain: plain))
                return (d, cands)
            }
            let container = TuyaClient.mediaContainerParse(
                data: data, mediaKey: mediaKey, fileKey: fileKey,
                extraKeys: extraKeys)
            d += "\n" + container.diag
            let chain = TuyaClient.mediaFrameChainParse(
                data: data, mediaKey: mediaKey, fileKey: fileKey,
                seeds: seeds, extraKeys: extraKeys)
            d += "\n" + chain.diag
            let deep = TuyaClient.mediaPayloadDeepParse(
                data: data, mediaKey: mediaKey, fileKey: fileKey,
                extraKeys: extraKeys)
            d += "\n" + deep.diag
            if let plain = deep.plain {
                cands.append((name: deep.how, plain: plain))
            }
            if let plain = chain.plain {
                cands.append((name: "帧链·\(chain.how)", plain: plain))
            }
            if let plain = container.plain {
                cands.append((name: "容器·\(container.how)", plain: plain))
            }
            cands += TuyaClient.mediaPlainCandidates(
                data: data, mediaKey: mediaKey, fileKey: fileKey,
                extraKeys: extraKeys)
            return (d, cands)
        }.value
        diag += probe.diag
        let candidates = probe.candidates
        for (how, rawPlain) in candidates {
            // 偏移扫描：ftyp 不在标准位置时从 ftyp 前 4 字节截起
            var plain = rawPlain
            if !Self.isVideoFile(plain),
               let range = plain.range(of: Data("ftyp".utf8),
                                       in: 0..<min(plain.count, 8192)),
               range.lowerBound >= 4 {
                plain = plain.subdata(in: (range.lowerBound - 4)..<plain.count)
            }
            if Self.isVideoFile(plain) || Self.isTSFile(plain) {
                let file = FileManager.default.temporaryDirectory
                    .appendingPathComponent("album-\(Int(cur.timestamp)).mp4")
                do { try plain.write(to: file, options: .atomic) } catch {
                    note = "视频落本地失败：\(error.localizedDescription)"; return
                }
                mjpegTask?.cancel(); mjpegFrames = []
                videoFile = file; player = AVPlayer(url: file)
                note = "视频已就绪（\(how)，\(plain.count / 1024) KB）。"
                diag += "\n命中变体：\(how)"
                return
            }
            // 第二十七版严格验证：帧 >2KB、真解码、尺寸合理、≥3 帧连续，
            // 随机 SOI 不算命中（第二十六版假命中教训）。
            let frames = TuyaClient.strictJPEGFrames(plain)
            if frames.count >= 3 {
                player = nil; videoFile = nil
                mjpegFrames = frames.map { $0.rotatedClockwise(degrees: cur.angle) }
                frameFPS = 10
                mjpegIndex = 0
                mjpegTask?.cancel()
                mjpegTask = Task { @MainActor in
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 / max(frameFPS, 1)))
                        if mjpegFrames.isEmpty { break }
                        mjpegIndex = (mjpegIndex + 1) % mjpegFrames.count
                    }
                }
                note = "视频已就绪（MJPEG \(frames.count) 帧，\(how)）；保存到相册时会转码为 MP4。"
                return
            }
            // 第二十七版 H.264 路线：SPS/PPS/IDR 严格识别后 VT 硬解逐帧。
            // 第三十一版：AVCC 长度前缀明文先转 Annex B 再识别/解码。
            var h264Plain = plain
            if TuyaClient.h264Info(h264Plain) == nil {
                for bigEndian in [true, false] {
                    if let annexB = TuyaClient.avccToAnnexB(plain, bigEndian: bigEndian),
                       TuyaClient.h264Info(annexB) != nil {
                        h264Plain = annexB; break
                    }
                }
            }
            if let info = TuyaClient.h264Info(h264Plain) {
                let decoded = Self.decodeH264Frames(h264Plain, sps: info.sps, pps: info.pps)
                if decoded.count >= 3 {
                    player = nil; videoFile = nil
                    mjpegFrames = decoded.map { $0.rotatedClockwise(degrees: cur.angle) }
                    frameFPS = 20
                    mjpegIndex = 0
                    mjpegTask?.cancel()
                    mjpegTask = Task { @MainActor in
                        while !Task.isCancelled {
                            try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 / max(frameFPS, 1)))
                            if mjpegFrames.isEmpty { break }
                            mjpegIndex = (mjpegIndex + 1) % mjpegFrames.count
                        }
                    }
                    note = "视频已就绪（H.264 \(info.width)×\(info.height) \(decoded.count) 帧，\(how)）；保存到相册时会转码为 MP4。"
                    diag += "\n严格命中 H.264：\(how)"
                    return
                }
            }
        }
        note = "事件视频解密后识别不出格式，暂时播不了。"
        diag += "\n下载 \(data.count) 字节，mediaKey 长 \(cur.mediaKey.count)，\(candidates.count) 个候选严格验证均未命中。"
    }

    static func isVideoFile(_ d: Data) -> Bool {
        d.count > 12 && d.subdata(in: 4..<8) == Data("ftyp".utf8)
    }

    static func isTSFile(_ d: Data) -> Bool {
        d.count > 376 && d[0] == 0x47 && d[188] == 0x47 && d[376] == 0x47
    }

    /// 第二十七版：H.264 Annex B → VT 硬解逐帧出图（同步解码）。
    /// AU 分组：slice NAL 的 first_mb_in_slice=0 且当前 AU 已有 slice 时开新 AU。
    static func decodeH264Frames(_ d: Data, sps: Data, pps: Data) -> [UIImage] {
        var desc: CMVideoFormatDescription? = nil
        let st: OSStatus = sps.withUnsafeBytes { spsRaw in
            pps.withUnsafeBytes { ppsRaw in
                let pointers: [UnsafePointer<UInt8>] = [
                    spsRaw.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    ppsRaw.baseAddress!.assumingMemoryBound(to: UInt8.self)]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2,
                    parameterSetPointers: pointers,
                    parameterSetSizes: [sps.count, pps.count],
                    nalUnitHeaderLength: 4, formatDescriptionOut: &desc)
            }
        }
        guard st == noErr, let desc else { return [] }
        final class Box: @unchecked Sendable { var images: [UIImage] = [] }
        let box = Box()
        var session: VTDecompressionSession? = nil
        // 新 SDK 的 DecodeFrame 必须带 completionHandler，帧在 handler 里收；
        // record 回调留空避免重复收帧。
        let callback: VTDecompressionOutputCallback = { _, _, _, _, _, _, _ in }
        var record = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: callback,
            decompressionOutputRefCon: Unmanaged.passUnretained(box).toOpaque())
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        guard VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault, formatDescription: desc,
            decoderSpecification: nil, imageBufferAttributes: attrs as CFDictionary,
            outputCallback: &record, decompressionSessionOut: &session) == noErr,
            let session else { return [] }
        defer { VTDecompressionSessionInvalidate(session) }

        func firstMbIsZero(_ nal: Data) -> Bool {
            // slice header 首个 ue(v) first_mb_in_slice：跳过 NAL 头与防竞争字节后读位
            var bits: [UInt8] = []
            let b = [UInt8](nal.dropFirst())
            var i = 0
            while i < b.count, bits.count < 4 {
                if i + 2 < b.count, b[i] == 0, b[i + 1] == 0, b[i + 2] == 3 {
                    bits.append(0); bits.append(0); i += 3
                } else { bits.append(b[i]); i += 1 }
            }
            guard let first = bits.first else { return true }
            return first & 0x80 != 0 // ue(v) 以 1 开头即值为 0
        }
        var aus: [[Data]] = []
        var current: [Data] = []
        var currentHasSlice = false
        for nal in TSDemuxer.splitNALs(d) {
            guard let first = nal.first, first & 0x80 == 0 else { continue }
            let type = first & 0x1F
            if type == 9 { // AUD：新 AU 起点
                if currentHasSlice { aus.append(current); current = []; currentHasSlice = false }
                continue
            }
            if (type == 1 || type == 5), currentHasSlice, firstMbIsZero(nal) {
                aus.append(current); current = []; currentHasSlice = false
            }
            if type == 1 || type == 5 { currentHasSlice = true }
            if type != 7, type != 8 { current.append(nal) }
            if aus.count >= 600 { break }
        }
        if currentHasSlice { aus.append(current) }

        for (idx, au) in aus.enumerated() {
            var avcc = Data()
            for nal in au {
                var len = UInt32(nal.count).bigEndian
                withUnsafeBytes(of: &len) { avcc.append(contentsOf: $0) }
                avcc.append(nal)
            }
            var block: CMBlockBuffer? = nil
            guard CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault, memoryBlock: nil,
                blockLength: avcc.count, blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil, offsetToData: 0, dataLength: avcc.count,
                flags: 0, blockBufferOut: &block) == noErr, let block,
                avcc.withUnsafeBytes({ raw in
                    CMBlockBufferReplaceDataBytes(
                        with: raw.baseAddress!, blockBuffer: block,
                        offsetIntoDestination: 0, dataLength: avcc.count)
                }) == noErr else { continue }
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 20),
                presentationTimeStamp: CMTime(value: CMTimeValue(idx), timescale: 20),
                decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer? = nil
            var size = avcc.count
            guard CMSampleBufferCreateReady(
                allocator: kCFAllocatorDefault, dataBuffer: block,
                formatDescription: desc, sampleCount: 1,
                sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                sampleSizeEntryCount: 1, sampleSizeArray: &size,
                sampleBufferOut: &sample) == noErr, let sample else { continue }
            VTDecompressionSessionDecodeFrame(
                session, sampleBuffer: sample, flags: [], infoFlagsOut: nil,
                completionHandler: { status, _, imageBuffer, _, _, _ in
                    guard status == noErr, let imageBuffer else { return }
                    let ci = CIImage(cvPixelBuffer: imageBuffer)
                    if let cg = CIContext().createCGImage(ci, from: ci.extent) {
                        box.images.append(UIImage(cgImage: cg))
                    }
                })
            if box.images.count >= 600 { break }
        }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        return box.images
    }

    static func maskedSnippet(_ data: Data) -> String {
        guard let text = String(data: data.prefix(600), encoding: .utf8) else { return "" }
        let masked = text.replacingOccurrences(
            of: "[A-Za-z0-9+/=_-]{24,}", with: "•••", options: .regularExpression)
        return String(masked.prefix(200)).replacingOccurrences(of: "\n", with: " ")
    }

    // MARK: 保存到系统相册（第二十版追加）

    private func saveImageToPhotos() {
        guard let image else { return }
        saving = true
        // image 已按 angle 顺时针旋转修正方向
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    saving = false; note = "相册权限没开，去系统设置里允许"
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) { ok, error in
                DispatchQueue.main.async {
                    saving = false
                    note = ok ? "封面图已保存到相册"
                        : "保存失败：\(error?.localizedDescription ?? "未知")"
                }
            }
        }
    }

    private func saveVideoToPhotos() async {
        if videoFile == nil, !mjpegFrames.isEmpty {
            saving = true; defer { saving = false }
            note = "正在把 MJPEG 转码为 MP4…"
            guard let mp4 = await Self.transcodeMJPEG(mjpegFrames, fps: frameFPS) else {
                note = "MJPEG 转码失败，视频没存上。"; return
            }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                note = "相册权限没开，去系统设置里允许"; return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: mp4)
                }
                note = "视频已保存到相册（MJPEG 已转码 MP4，方向已修正）"
            } catch { note = "保存失败：\(error.localizedDescription)" }
            return
        }
        guard let videoFile else { return }
        saving = true
        defer { saving = false }
        note = "正在导出方向修正后的视频…"
        // 先导出顺时针 90° 修正版，失败则存原文件并如实说明
        var toSave = videoFile
        var rotated = true
        if let exported = await Self.exportRotated(videoFile, degrees: item.angle) {
            toSave = exported
        } else {
            rotated = false
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            note = "相册权限没开，去系统设置里允许"; return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: toSave)
            }
            note = rotated ? "视频已保存到相册（方向已修正）"
                           : "视频已保存到相册（方向修正导出失败，存的是原方向）"
        } catch {
            note = "保存失败：\(error.localizedDescription)"
        }
    }

    /// MJPEG 帧序列转 MP4（10fps，与逐帧播放一致）。
    static func transcodeMJPEG(_ frames: [UIImage], fps: Int = 10) async -> URL? {
        guard let first = frames.first, let cg = first.cgImage else { return nil }
        let w = cg.width - cg.width % 2, h = cg.height - cg.height % 2
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("album-mjpeg-\(Int(Date().timeIntervalSince1970)).mp4")
        guard let writer = try? AVAssetWriter(outputURL: out, fileType: .mp4) else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w, AVVideoHeightKey: h])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: w,
                kCVPixelBufferHeightKey as String: h])
        guard writer.canAdd(input) else { return nil }
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        for (idx, frame) in frames.enumerated() {
            while !input.isReadyForMoreMediaData {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32ARGB, nil, &pb)
            guard let pb else { return nil }
            CVPixelBufferLockBaseAddress(pb, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb),
                                   width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue),
               let fcg = frame.cgImage {
                ctx.draw(fcg, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(idx), timescale: CMTimeScale(max(fps, 1))))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed ? out : nil
    }

    /// 把横躺视频导出为顺时针旋转后的竖屏文件（angle=90 时）。
    static func exportRotated(_ url: URL, degrees: Int) async -> URL? {
        let deg = ((degrees % 360) + 360) % 360
        guard deg == 90 || deg == 270 else { return url }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let duration = try? await asset.load(.duration)
        else { return nil }
        let comp = AVMutableComposition()
        guard let compTrack = comp.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              (try? compTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration),
                of: track, at: .zero)) != nil
        else { return nil }
        if let audio = try? await asset.loadTracks(withMediaType: .audio).first,
           let compAudio = comp.addMutableTrack(
            withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try? compAudio.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration), of: audio, at: .zero)
        }
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: compTrack)
        // 顺时针 90°：先平移再旋转（与封面图 rotatedClockwise 同向）
        let transform = deg == 90
            ? CGAffineTransform(translationX: natural.height, y: 0)
                .rotated(by: .pi / 2)
            : CGAffineTransform(translationX: 0, y: natural.width)
                .rotated(by: -.pi / 2)
        layer.setTransform(transform, at: .zero)
        instruction.layerInstructions = [layer]
        let videoComp = AVMutableVideoComposition()
        videoComp.instructions = [instruction]
        videoComp.renderSize = CGSize(width: natural.height, height: natural.width)
        videoComp.frameDuration = CMTime(value: 1, timescale: 30)
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("album-rotated-\(Int(Date().timeIntervalSince1970)).mp4")
        guard let session = AVAssetExportSession(
            asset: comp, presetName: AVAssetExportPresetHighestQuality)
        else { return nil }
        session.videoComposition = videoComp
        session.outputURL = out
        session.outputFileType = .mp4
        await session.export()
        return session.status == .completed ? out : nil
    }

}

// MARK: - 功能页（临时密码 / 成员 / 联动 / 锁设置）

struct FeaturesView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    navRow(icon: "number.square.fill", title: "临时密码",
                           subtitle: "创建/列表/删除，7 位密码") { TempPasswordView() }
                    navRow(icon: "person.2.fill", title: "成员管理",
                           subtitle: "家庭成员与指纹等解锁方式") { MembersView() }
                    navRow(icon: "link.circle.fill", title: "智能联动",
                           subtitle: "家庭场景列表与触发") { ScenesView() }
                    navRow(icon: "lock.shield.fill", title: "锁设置",
                           subtitle: "远程开锁开关与可下发 DP") { LockSettingsView() }
                }
                .padding()
            }
            .themedBackground()
            .navigationTitle("功能")
            .toolbarBackground(.hidden, for: .navigationBar)
        }
    }

    private func navRow<Destination: View>(icon: String, title: String,
                                           subtitle: String,
                                           @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 14) {
                GlassIcon(icon: icon, size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
            .glassCard(corner: 20)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 临时密码

struct TempPasswordView: View {
    @EnvironmentObject var model: AppModel
    @State private var showAdd = false
    @State private var note = ""
    @State private var deleteTarget: TempPasswordItem? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if !model.tempPasswordMessage.isEmpty {
                    Text(model.tempPasswordMessage).font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(model.tempPasswords) { item in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).font(.subheadline.bold())
                            Text("\(item.effectiveText) 生效 · \(item.invalidText) 失效")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(item.phaseText).font(.caption)
                                .foregroundStyle(item.phaseText == "已下发" ? .green : .orange)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            deleteTarget = item
                        } label: {
                            Image(systemName: "trash")
                        }
                    }
                    .padding(12)
                    .glassCard(corner: 16)
                }
                if !note.isEmpty {
                    Text(note).font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
        .themedBackground()
        .navigationTitle("临时密码")
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { showAdd = true } label: { Image(systemName: "plus") }
            Button {
                Task { await model.loadTempPasswords() }
            } label: {
                if model.featureBusy { ProgressView() }
                else { Image(systemName: "arrow.clockwise") }
            }
        }
        .task { if model.hasCredentials { await model.loadTempPasswords() } }
        .sheet(isPresented: $showAdd) {
            AddTempPasswordView { msg in note = msg }
                .environmentObject(model)
        }
        .alert("删除临时密码？", isPresented: Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } })) {
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("删除", role: .destructive) {
                if let target = deleteTarget {
                    Task { note = await model.deleteTempPassword(target) }
                }
                deleteTarget = nil
            }
        } message: {
            Text("删除后该密码立即失效。")
        }
    }
}

struct AddTempPasswordView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var onDone: (String) -> Void

    @State private var password = ""
    @State private var name = ""
    @State private var effective = Date()
    @State private var invalid = Date().addingTimeInterval(24 * 3600)
    @State private var repeatOn = false
    @State private var weekdays: Set<Int> = [0, 1, 2, 3, 4, 5, 6]
    @State private var dayStart = Calendar.current.date(
        bySettingHour: 0, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var dayEnd = Calendar.current.date(
        bySettingHour: 23, minute: 59, second: 0, of: Date()) ?? Date()
    @State private var note = ""
    @State private var saving = false

    private let weekdayNames = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    var body: some View {
        NavigationStack {
            Form {
                Section("密码（7 位数字）") {
                    HStack {
                        TextField("输入 7 位密码", text: $password)
                            .keyboardType(.numberPad)
                            .font(.title3.monospaced())
                        Button("随机生成") {
                            password = (0..<7).map { _ in String(Int.random(in: 0...9)) }
                                .joined()
                        }
                    }
                    TextField("密码名称（选填）", text: $name)
                }
                Section("有效期") {
                    DatePicker("生效时间", selection: $effective)
                    DatePicker("失效时间", selection: $invalid)
                }
                Section {
                    Toggle("重复（周期性）", isOn: $repeatOn)
                    if repeatOn {
                        HStack(spacing: 6) {
                            ForEach(0..<7, id: \.self) { d in
                                Button(weekdayNames[d]) {
                                    if weekdays.contains(d) { weekdays.remove(d) }
                                    else { weekdays.insert(d) }
                                }
                                .font(.caption)
                                .padding(.horizontal, 7).padding(.vertical, 5)
                                .background(weekdays.contains(d)
                                            ? Color.orange : Color.gray.opacity(0.2),
                                            in: Capsule())
                                .foregroundStyle(weekdays.contains(d) ? .white : .primary)
                                .buttonStyle(.plain)
                            }
                        }
                        DatePicker("每天开始", selection: $dayStart,
                                   displayedComponents: .hourAndMinute)
                        DatePicker("每天结束", selection: $dayEnd,
                                   displayedComponents: .hourAndMinute)
                    }
                }
                if !note.isEmpty {
                    Section { Text(note).font(.footnote) }
                }
            }
            .scrollContentBackground(.hidden)
            .themedBackground()
            .navigationTitle("添加临时密码")
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存") {
                        Task { await save() }
                    }
                    .disabled(saving)
                }
            }
        }
    }

    private func save() async {
        guard password.count == 7, password.allSatisfy(\.isNumber) else {
            note = "密码必须是 7 位数字（Wi-Fi 锁规格）"; return
        }
        guard invalid > effective else { note = "失效时间要晚于生效时间"; return }
        saving = true
        defer { saving = false }
        let cal = Calendar.current
        let startMin = cal.component(.hour, from: dayStart) * 60
            + cal.component(.minute, from: dayStart)
        let endMin = cal.component(.hour, from: dayEnd) * 60
            + cal.component(.minute, from: dayEnd)
        let msg = await model.createTempPassword(
            name: name, password: password, effective: effective, invalid: invalid,
            repeatOn: repeatOn, weekdays: weekdays,
            dayStartMin: startMin, dayEndMin: endMin)
        note = msg
        if msg.hasPrefix("已创建") {
            onDone(msg)
            dismiss()
        }
    }
}

// MARK: - 成员

struct MembersView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if !model.membersMessage.isEmpty {
                    Text(model.membersMessage).font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(model.members) { member in
                    HStack(spacing: 12) {
                        GlassIcon(icon: "person.crop.circle.fill", size: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(member.name).font(.subheadline.bold())
                                Text(member.roleText).font(.caption)
                                    .padding(.horizontal, 8).padding(.vertical, 2)
                                    .background(Color.white.opacity(0.14), in: Capsule())
                            }
                            if member.unlockNames.isEmpty {
                                Text("未关联解锁方式").font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(member.unlockNames.joined(separator: "、"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .padding(12)
                    .glassCard(corner: 16)
                }
            }
            .padding()
        }
        .themedBackground()
        .navigationTitle("成员管理")
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button {
                Task { await model.loadMembers() }
            } label: {
                if model.featureBusy { ProgressView() }
                else { Image(systemName: "arrow.clockwise") }
            }
        }
        .task { if model.hasCredentials { await model.loadMembers() } }
    }
}

// MARK: - 智能联动

struct ScenesView: View {
    @EnvironmentObject var model: AppModel
    @State private var note = ""
    @State private var triggerTarget: SceneItem? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if !model.scenesMessage.isEmpty {
                    Text(model.scenesMessage).font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(model.scenes) { scene in
                    HStack(spacing: 12) {
                        GlassIcon(icon: "link.circle.fill", size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(scene.name).font(.subheadline.bold())
                            Text(scene.homeName).font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("触发") { triggerTarget = scene }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                    }
                    .padding(12)
                    .glassCard(corner: 16)
                }
                if !note.isEmpty {
                    Text(note).font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
        .themedBackground()
        .navigationTitle("智能联动")
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button {
                Task { await model.loadScenes() }
            } label: {
                if model.featureBusy { ProgressView() }
                else { Image(systemName: "arrow.clockwise") }
            }
        }
        .task { if model.hasCredentials { await model.loadScenes() } }
        .alert("触发场景？", isPresented: Binding(
            get: { triggerTarget != nil },
            set: { if !$0 { triggerTarget = nil } })) {
            Button("取消", role: .cancel) { triggerTarget = nil }
            Button("触发") {
                if let target = triggerTarget {
                    Task { note = await model.triggerScene(target) }
                }
                triggerTarget = nil
            }
        } message: {
            Text(triggerTarget.map { "将执行「\($0.name)」的全部动作。" } ?? "")
        }
    }
}

// MARK: - 锁设置

struct LockSettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var note = ""
    @State private var pending: (label: String, action: () async -> String)? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if !model.remoteUnlockTypes.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("开锁设置").font(.headline)
                        ForEach(Array(model.remoteUnlockTypes.enumerated()),
                                id: \.offset) { _, item in
                            HStack {
                                Text(item.label)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { item.open },
                                    set: { newValue in
                                        pending = (label: "\(item.label)\(newValue ? "开" : "关")",
                                                   action: {
                                                       await model.setRemoteUnlock(
                                                           type: item.type, open: newValue)
                                                   })
                                    }))
                                    .labelsHidden()
                            }
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(corner: 18)
                }

                if !model.readOnlyStates.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("锁状态（只读）").font(.headline)
                        ForEach(Array(model.readOnlyStates.enumerated()),
                                id: \.offset) { _, item in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.label)
                                    Text(item.code).font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(item.value).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(corner: 18)
                }

                if !model.lockSettings.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("摄像头 / 设备开关（指令集下发）").font(.headline)
                        ForEach(model.lockSettings) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.label)
                                    if item.label != item.code {
                                        Text(item.code).font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { item.isOn },
                                    set: { newValue in
                                        pending = (label: "\(item.label)\(newValue ? "开" : "关")",
                                                   action: {
                                                       await model.setLockSetting(
                                                           item, on: newValue)
                                                   })
                                    }))
                                    .labelsHidden()
                            }
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(corner: 18)
                }

                if !model.lockSettingsMessage.isEmpty {
                    Text(model.lockSettingsMessage).font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !note.isEmpty {
                    Text(note).font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
        .themedBackground()
        .navigationTitle("锁设置")
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button {
                Task { await model.loadLockSettings() }
            } label: {
                if model.featureBusy { ProgressView() }
                else { Image(systemName: "arrow.clockwise") }
            }
        }
        .task { if model.hasCredentials { await model.loadLockSettings() } }
        .alert("确认修改？", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } })) {
            Button("取消", role: .cancel) { pending = nil }
            Button("确认") {
                if let p = pending {
                    Task { note = await p.action() }
                }
                pending = nil
            }
        } message: {
            Text(pending.map { "将下发：\($0.label)。写操作请确认。" } ?? "")
        }
    }
}
