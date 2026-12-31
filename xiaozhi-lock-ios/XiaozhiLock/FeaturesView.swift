import SwiftUI
import UIKit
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

/// 相册事件详情：大图 + 事件视频官方播放器播放/保存到相册（第三十七版 v5.5）。
/// albums-media 字段：fileUrl/fileKey 封面图，mediaPath/mediaKey/mediaBucket
/// 事件视频。播放走涂鸦官方 RecordVideo 组件（RecordPlayerView），
/// 旧容器解密探针路径已移除。
struct AlbumDetailView: View {
    @EnvironmentObject var model: AppModel
    let item: AlbumItem
    @State private var image: UIImage? = nil
    @State private var note = ""
    @State private var loadingVideo = false
    @State private var saving = false
    @State private var diag = ""
    @State private var videoData: Data? = nil
    @State private var videoSignedURL = ""
    @State private var videoMediaKey = ""
    @State private var videoAngle = 90
    @State private var exportToken = 0
    @State private var autoExport = false
    @State private var exportingVideo = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let videoData {
                    RecordPlayerView(
                        data: videoData,
                        signedURL: videoSignedURL,
                        mediaKey: videoMediaKey,
                        initialAngle: videoAngle,
                        exportToken: exportToken,
                        autoExport: autoExport,
                        onDiag: { line in
                            diag += "\n" + line
                            if exportingVideo {
                                // 保存中的提示由保存回调管，不被播放状态覆盖
                            } else if line.contains("播放器状态：playing") {
                                note = ""
                            } else if line.contains("播放器状态：fail")
                                        || line.contains("失败")
                                        || line.contains("未就绪") {
                                note = "事件视频播放失败，展开诊断详情截图发我。"
                            }
                        },
                        onExportEvent: { message, busy in
                            note = message
                            exportingVideo = busy
                            if !busy { autoExport = false }
                        })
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
                        Label(loadingVideo ? "正在获取视频…" : "播放事件视频",
                              systemImage: "play.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(loadingVideo || exportingVideo)
                    Button {
                        if videoData != nil {
                            exportToken += 1
                        } else {
                            Task { await loadVideo(exportAfterLoad: true) }
                        }
                    } label: {
                        Label(exportingVideo ? "正在保存视频…" : "保存视频到相册",
                              systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity).padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .disabled(loadingVideo || exportingVideo)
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

    /// 官方方式：重拉最新条目 → door-lock/media/url 换签名 media_url →
    /// 原生下载事件文件 → 官方 RecordVideo 播放器同源播放。
    private func loadVideo(exportAfterLoad: Bool = false) async {
        loadingVideo = true; defer { loadingVideo = false }
        self.autoExport = exportAfterLoad
        note = "正在获取签名视频地址…"; diag = ""
        videoData = nil
        var cur = item
        if let fresh = await model.refreshAlbumVideo(for: item) { cur = fresh }
        let signed = await model.signedAlbumVideoURL(for: cur)
        diag = signed.diag
        guard let url = signed.url else {
            self.autoExport = false
            note = "事件视频暂时播不了：官方签名地址没拿到，封面可正常看和保存。"
            return
        }
        guard !cur.mediaKey.isEmpty else {
            self.autoExport = false
            note = "事件视频暂时播不了：这条事件没给 mediaKey，封面可正常看和保存。"
            diag += "\nmediaKey 为空"
            return
        }
        note = "正在下载事件视频…"
        guard let (data, response) = try? await URLSession.shared.data(from: url) else {
            self.autoExport = false
            note = "事件视频下载失败（网络错误）。"; return
        }
        let http = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard http == 200, data.count > 1024 else {
            self.autoExport = false
            note = "事件视频下载失败（HTTP \(http)）。"
            diag += "\n下载 \(data.count) 字节"
            return
        }
        diag += "\n下载 \(data.count) 字节，mediaKey 长 \(cur.mediaKey.count)，angle \(cur.angle)"
        videoSignedURL = url.absoluteString
        videoMediaKey = cur.mediaKey
        videoAngle = cur.angle
        videoData = data
        note = "官方播放器加载中…"
    }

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
