import SwiftUI
import UIKit
import AVKit
import Photos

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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let player {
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
                    if videoFile != nil {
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

    /// 第二十版：点播放先重拉 albums-media 拿最新 mediaPath/mediaKey
    /// （签名地址可能过期），再逐个试候选 URL，哪个 HTTP 200 用哪个；
    /// 非 200 不把错误页当密文解密，响应体打码显示便于定位。
    private func loadVideo() async {
        loadingVideo = true
        defer { loadingVideo = false }
        note = "正在获取最新视频地址…"
        var cur = item
        if let fresh = await model.refreshAlbumVideo(for: item) {
            cur = fresh
        }
        let candidates = Self.videoURLCandidates(cur)
        guard !candidates.isEmpty else {
            note = "视频地址拼不出完整 URL（mediaPath=\(String(cur.mediaPath.prefix(40)))…，bucket=\(cur.mediaBucket)），截图发我定位。"
            return
        }
        var attempts: [String] = []
        for (idx, url) in candidates.enumerated() {
            let structure = "host=\(url.host ?? "?") 路径段=\(url.pathComponents.count - 1) query=\(url.query?.split(separator: "&").map { String($0.split(separator: "=").first ?? "") }.joined(separator: ",") ?? "无")"
            guard let (data, response) = try? await URLSession.shared.data(from: url) else {
                attempts.append("候选\(idx + 1) 网络错误（\(structure)）")
                continue
            }
            let http = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard http == 200, data.count > 1024 else {
                let body = Self.maskedSnippet(data)
                attempts.append("候选\(idx + 1) HTTP \(http) \(data.count)字节（\(structure)）\(body.isEmpty ? "" : "：\(body)")")
                continue
            }
            // 解密后校验文件头：mp4/mov 的 ftyp 在偏移 4
            var plain = TuyaClient.decryptAlbumCover(data: data, fileKey: cur.mediaKey)
            var how = "AES/CBC 解密"
            if plain == nil || !Self.isVideoFile(plain!) {
                if Self.isVideoFile(data) { plain = data; how = "未解密直读" }
            }
            guard let plain, Self.isVideoFile(plain) else {
                let head = (plain ?? data).prefix(8).map { String(format: "%02x", $0) }.joined(separator: " ")
                attempts.append("候选\(idx + 1) HTTP 200 \(data.count)字节但解密后不是视频文件（头 \(head)）")
                continue
            }
            let ext = "mp4"
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("album-\(Int(cur.timestamp)).\(ext)")
            do {
                try plain.write(to: file, options: .atomic)
            } catch {
                note = "视频落本地失败：\(error.localizedDescription)"
                return
            }
            videoFile = file
            player = AVPlayer(url: file)
            note = "视频已就绪（候选\(idx + 1)，\(how)，\(plain.count / 1024) KB）。"
            return
        }
        note = "事件视频下载失败：\n" + attempts.joined(separator: "\n")
    }

    static func isVideoFile(_ d: Data) -> Bool {
        d.count > 12 && d.subdata(in: 4..<8) == Data("ftyp".utf8)
    }

    /// 响应体前 200 字，长串（签名/路径段）打码。
    static func maskedSnippet(_ data: Data) -> String {
        guard let text = String(data: data.prefix(600), encoding: .utf8) else { return "" }
        let masked = text.replacingOccurrences(
            of: "[A-Za-z0-9+/=_-]{24,}", with: "•••", options: .regularExpression)
        return String(masked.prefix(200))
            .replacingOccurrences(of: "\n", with: " ")
    }

    /// 候选 URL：原样完整地址优先；相对路径依次拼封面图域名（同仓库
    /// 大概率同域）、bucket.cos.tuyacn.com、bucket 本身（带点时）、
    /// bucket.cos.ap-shanghai.myqcloud.com。去重保序。
    static func videoURLCandidates(_ item: AlbumItem) -> [URL] {
        var out: [URL] = []
        func add(_ str: String) {
            if let u = URL(string: str), !out.contains(u) { out.append(u) }
        }
        let raw = item.mediaPath.trimmingCharacters(in: .whitespaces)
        if raw.hasPrefix("http") { add(raw); return out }
        let path = raw.hasPrefix("/") ? raw : "/\(raw)"
        let bucket = item.mediaBucket
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var hosts: [String] = []
        if let coverHost = URL(string: item.fileURL)?.host { hosts.append(coverHost) }
        if bucket.contains(".") { hosts.append(bucket) }
        if !bucket.isEmpty {
            hosts.append("\(bucket).cos.tuyacn.com")
            hosts.append("\(bucket).cos.ap-shanghai.myqcloud.com")
        }
        for h in hosts { add("https://\(h)\(path)") }
        // 路径首段若已含 bucket 名，再试去掉首段的变体
        if !bucket.isEmpty, path.hasPrefix("/\(bucket)/") {
            let stripped = String(path.dropFirst(bucket.count + 1))
            for h in hosts { add("https://\(h)\(stripped)") }
        }
        return out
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
