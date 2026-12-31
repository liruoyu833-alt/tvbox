import SwiftUI
import Combine
import PhotosUI
import AVKit
import UniformTypeIdentifiers
import UIKit

// MARK: - 通用小组件
struct GlassCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
    }
}

struct FeatureButton: View {
    let icon: String
    let title: String
    let colors: [Color]
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 44, height: 44)
                    Image(systemName: icon).font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
                }
                Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(.primary)
                Spacer()
            }
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}

/// 长按连发按钮
struct RepeatButton<Label: View>: View {
    var interval: Double = 0.3
    let action: () -> Void
    @ViewBuilder var label: Label
    @State private var timer: Timer?
    @State private var pressing = false
    var body: some View {
        label
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !pressing else { return }
                    pressing = true
                    action()
                    timer?.invalidate()
                    timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in action() }
                }
                .onEnded { _ in
                    pressing = false
                    timer?.invalidate(); timer = nil
                })
    }
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .systemPink
        v.activeTintColor = .systemPink
        v.prioritizesVideoDevices = true
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// 触屏板：滑动=方向+鼠标位移，点按=OK，双指点按=返回
struct TouchPad: UIViewRepresentable {
    var onSwipe: (Int, Int) -> Void   // dx, dy 累积位移
    var onTap: () -> Void
    var onTwoFingerTap: () -> Void
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.6)
        v.layer.cornerRadius = 20
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        v.addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        v.addGestureRecognizer(tap)
        let two = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.twoTap))
        two.numberOfTouchesRequired = 2
        v.addGestureRecognizer(two)
        tap.require(toFail: two)
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    final class Coordinator: NSObject {
        var parent: TouchPad
        var last: CGPoint = .zero
        var accX: CGFloat = 0, accY: CGFloat = 0
        init(parent: TouchPad) { self.parent = parent }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: g.view)
            if g.state == .began { last = .zero; accX = 0; accY = 0 }
            let dx = t.x - last.x, dy = t.y - last.y
            last = t
            accX += dx; accY += dy
            if abs(accX) > 6 || abs(accY) > 6 {
                parent.onSwipe(Int(accX), Int(accY))
                accX = 0; accY = 0
            }
        }
        @objc func tap() { parent.onTap() }
        @objc func twoTap() { parent.onTwoFingerTap() }
    }
}

/// PhotosPicker 视频文件
struct MovieFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mp4" : received.file.pathExtension
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pick-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: tmp)
            return MovieFile(url: tmp)
        }
    }
}

enum ActiveSheet: Identifiable {
    case devices, screenshot, apps, install, touchpad, history, linkCast
    var id: Int { hashValue }
}

// MARK: - 主界面
struct ContentView: View {
    @EnvironmentObject var tv: TVModel
    @State private var tab = 0
    @State private var sheet: ActiveSheet?
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var importerKind = ""
    @State private var showImporter = false

    var body: some View {
        TabView(selection: $tab) {
            homePage.tabItem { Label("首页", systemImage: "house.fill") }.tag(0)
            castPage.tabItem { Label("影视投屏", systemImage: "play.rectangle.fill") }.tag(1)
            remotePage.tabItem { Label("遥控器", systemImage: "dot.radiowaves.left.and.right") }.tag(2)
            myPage.tabItem { Label("我的", systemImage: "person.crop.circle.fill") }.tag(3)
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .devices: DeviceSheet()
            case .screenshot: ScreenshotSheet()
            case .apps: AppsSheet()
            case .install: InstallSheet()
            case .touchpad: TouchpadSheet()
            case .history: HistorySheet()
            case .linkCast: LinkCastSheet()
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .any(of: [.images, .videos]))
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let movie = try? await item.loadTransferable(type: MovieFile.self) {
                    await MainActor.run { tv.castLocalFile(movie.url, kind: "video") }
                } else if let data = try? await item.loadTransferable(type: Data.self) {
                    await MainActor.run { tv.castImageData(data) }
                } else {
                    await MainActor.run { tv.setStatus("选的照片/视频读不出来") }
                }
                await MainActor.run { photoItem = nil }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: importerTypes) { result in
            switch result {
            case .success(let url):
                tv.castLocalFile(url, kind: importerKind)
            case .failure(let e):
                tv.setStatus("选文件失败：\(e.localizedDescription)")
            }
        }
        .onChange(of: tv.screenshotTick) { _, _ in sheet = .screenshot }
        .onChange(of: tv.historyTick) { _, _ in sheet = .history }
    }

    private var importerTypes: [UTType] {
        switch importerKind {
        case "audio": return [.audio]
        default: return [.pdf, .plainText, .rtf, .data]
        }
    }

    private var bg: some View {
        LinearGradient(colors: [Color.blue.opacity(0.14), Color.purple.opacity(0.10), Color.clear],
                       startPoint: .top, endPoint: .bottom).ignoresSafeArea()
    }

    // MARK: 首页
    private var homePage: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    deviceCard
                    if !tv.status.isEmpty {
                        Text(tv.status).font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        mirrorButton
                        FeatureButton(icon: "photo.on.rectangle.angled", title: "图片/视频投屏", colors: [.blue, .cyan]) {
                            if tv.require() { showPhotoPicker = true }
                        }
                        FeatureButton(icon: "link", title: "链接投屏", colors: [.indigo, .blue]) {
                            if tv.require() { sheet = .linkCast }
                        }
                        FeatureButton(icon: "music.note", title: "音乐投屏", colors: [.pink, .purple]) {
                            if tv.require() { importerKind = "audio"; showImporter = true }
                        }
                        FeatureButton(icon: "doc.fill", title: "文档投屏", colors: [.orange, .yellow]) {
                            if tv.require() { importerKind = "doc"; showImporter = true }
                        }
                        FeatureButton(icon: "hand.point.up.left.fill", title: "远程控制", colors: [.purple, .indigo]) {
                            if tv.require() { sheet = .touchpad }
                        }
                        FeatureButton(icon: "camera.viewfinder", title: "截屏分享", colors: [.green, .teal]) {
                            if tv.require() { tv.send("225>>"); tv.setStatus("截屏中…") }
                        }
                        FeatureButton(icon: "arrow.up.app.fill", title: "应用推送", colors: [.blue, .purple]) {
                            if tv.require() { sheet = .install }
                        }
                        FeatureButton(icon: "square.grid.2x2.fill", title: "电视应用管理", colors: [.teal, .green]) {
                            if tv.require() { sheet = .apps }
                        }
                    }
                    Text("链接投屏替代官方网盘投屏：粘贴视频直链即可。手机镜像走系统 AirPlay。")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .background(bg)
            .navigationTitle("小智多屏")
        }
    }

    private var mirrorButton: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(LinearGradient(colors: [.pink, .red], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 44, height: 44)
                Image(systemName: "iphone.radiowaves.left.and.right").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("手机镜像").font(.system(size: 16, weight: .medium))
                Text("AirPlay").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            AirPlayButton().frame(width: 36, height: 36)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
    }

    private var deviceCard: some View {
        Button { sheet = .devices } label: {
            GlassCard {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 50, height: 50)
                        Image(systemName: "tv.fill").foregroundStyle(.white).font(.system(size: 22))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle().fill(tv.connected ? Color.green : Color.gray).frame(width: 9, height: 9)
                            Text(tv.connected ? (tv.model.isEmpty ? "电视" : tv.model) : (tv.connecting ? "连接中…" : "未连接电视"))
                                .font(.headline).foregroundStyle(.primary)
                        }
                        Text(tv.connected ? tv.tvIP : "点按搜索 / 切换电视")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .padding(16)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: 影视投屏
    @State private var castLink = ""
    @State private var seekValue: Double = 0
    @State private var seeking = false
    private let pollTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private var castPage: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    deviceCard
                    GlassCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("链接投屏").font(.headline)
                            TextField("粘贴视频直链 https://…", text: $castLink, axis: .vertical)
                                .lineLimit(2...4)
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                            Button {
                                let u = castLink.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard u.hasPrefix("http") else { tv.setStatus("链接要以 http 开头"); return }
                                let title = URL(string: u)?.lastPathComponent ?? "视频"
                                tv.castVideo(url: u, title: title)
                            } label: {
                                Label("投到电视", systemImage: "play.tv.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            Button {
                                if tv.require() { showPhotoPicker = true }
                            } label: {
                                Label("选手机里的视频/图片", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(16)
                    }
                    GlassCard {
                        VStack(spacing: 14) {
                            Text(tv.playState.isEmpty ? "播放控制" : "状态：\(tv.playState)").font(.headline)
                            HStack {
                                Text(fmtTime(seeking ? seekValue : tv.playPosition)).font(.footnote.monospacedDigit())
                                Slider(value: Binding(get: { seeking ? seekValue : tv.playPosition },
                                                      set: { seekValue = $0 }),
                                       in: 0...max(tv.playDuration, 1)) { editing in
                                    seeking = editing
                                    if !editing, tv.require() {
                                        tv.send("132>>\(Int(seekValue * 1000))")
                                    }
                                }
                                Text(fmtTime(tv.playDuration)).font(.footnote.monospacedDigit())
                            }
                            HStack(spacing: 18) {
                                controlBtn("pause.fill", "暂停") { tv.send("135>>") }
                                controlBtn("play.fill", "恢复") { tv.send("134>>") }
                                controlBtn("stop.fill", "停止") { tv.send("129>>"); tv.hasCast = false }
                            }
                        }
                        .padding(16)
                    }
                    if !tv.status.isEmpty {
                        Text(tv.status).font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
            }
            .background(bg)
            .navigationTitle("影视投屏")
            .onReceive(pollTimer) { _ in
                guard tv.connected, tv.hasCast, tab == 1 else { return }
                tv.sendRaw("141>>"); tv.sendRaw("142>>"); tv.sendRaw("139>>")
            }
        }
    }

    private func fmtTime(_ s: Double) -> String {
        guard s.isFinite, s >= 0 else { return "0:00" }
        let t = Int(s)
        return String(format: "%d:%02d", t / 60, t % 60)
    }
    private func controlBtn(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption)
            }
            .frame(width: 64, height: 56)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    // MARK: 遥控器
    @State private var remoteMode = 0  // 0按键 1触屏
    @State private var confirmPower = false
    @State private var confirmClean = false
    @State private var keyboardText = ""
    @State private var voiceText = ""
    @State private var showNumbers = false
    @State private var volEditing = false

    private var remotePage: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("", selection: $remoteMode) {
                        Text("按键遥控").tag(0)
                        Text("触屏遥控").tag(1)
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 8) {
                        topBtn("power", "电源", .red) { if tv.require() { confirmPower = true } }
                        topBtn("camera.viewfinder", "屏幕截图", .blue) { if tv.require() { tv.send("225>>") } }
                        topBtn("clock.arrow.circlepath", "历史记录", .purple) { if tv.require() { tv.send("246>>") } }
                        topBtn("keyboard", "键盘输入", .teal) { tv.setStatus("键盘输入框在遥控器页下方") }
                        topBtn("trash", "深度清理", .orange) { if tv.require() { confirmClean = true } }
                    }

                    if remoteMode == 0 {
                        dpad
                    } else {
                        touchArea(height: 320)
                    }

                    HStack(spacing: 12) {
                        VStack(spacing: 0) {
                            RepeatButton(interval: 0.2) { tv.key(21) } label: {
                                Image(systemName: "speaker.wave.3.fill").frame(width: 64, height: 52)
                            }
                            Divider().frame(width: 40)
                            RepeatButton(interval: 0.2) { tv.key(22) } label: {
                                Image(systemName: "speaker.wave.1.fill").frame(width: 64, height: 52)
                            }
                        }
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 32))
                        VStack(spacing: 10) {
                            HStack(spacing: 12) {
                                circleBtn("house.fill") { tv.key(19) }
                                circleBtn("arrow.uturn.backward") { tv.key(16) }
                                circleBtn("line.3.horizontal") { tv.key(18) }
                            }
                            HStack(spacing: 12) {
                                circleBtn(tv.muted ? "speaker.slash.fill" : "speaker.fill") {
                                    tv.send("131>>\(tv.muted ? "false" : "true")")
                                }
                                circleBtn("rectangle.on.rectangle") { tv.key(29) }
                                circleBtn("number") { withAnimation { showNumbers.toggle() } }
                            }
                        }
                        Spacer()
                    }

                    GlassCard {
                        VStack(spacing: 8) {
                            HStack {
                                Text("音量 \(Int(tv.volume))").font(.subheadline)
                                Spacer()
                                Button("刷新") { tv.send("136>>"); tv.send("140>>") }.font(.footnote)
                            }
                            Slider(value: $tv.volume, in: 0...100) { editing in
                                volEditing = editing
                                if !editing { tv.send("130>>\(Int(tv.volume))") }
                            }
                        }
                        .padding(14)
                    }

                    if showNumbers {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 10) {
                            ForEach(1...9, id: \.self) { n in
                                Button("\(n)") { tv.key(n) }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                            }
                            Button("0") { tv.key(10) }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .font(.headline)
                    }

                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("键盘输入").font(.headline)
                            HStack {
                                TextField("输入文字发到电视", text: $keyboardText)
                                    .textFieldStyle(.roundedBorder)
                                Button("发送") {
                                    guard tv.require(), !keyboardText.isEmpty else { return }
                                    tv.send("155>>\(keyboardText)")
                                    keyboardText = ""
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            Button("请求电视弹出键盘") { tv.send("249") }.font(.footnote)
                            Divider()
                            Text("语音指令（可用键盘麦克风听写）").font(.headline)
                            HStack {
                                TextField("例如：打开爱奇艺", text: $voiceText)
                                    .textFieldStyle(.roundedBorder)
                                Button("发送") {
                                    guard tv.require(), !voiceText.isEmpty else { return }
                                    tv.send("233pcm_text>>6>>\(voiceText)")
                                    voiceText = ""
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                        .padding(14)
                    }
                    if !tv.status.isEmpty {
                        Text(tv.status).font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
            }
            .background(bg)
            .navigationTitle("遥控器")
            .confirmationDialog("确认按电源键？电视会待机/唤醒", isPresented: $confirmPower, titleVisibility: .visible) {
                Button("电源", role: .destructive) { tv.key(20) }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("确认深度清理电视？", isPresented: $confirmClean, titleVisibility: .visible) {
                Button("清理", role: .destructive) { tv.send("247>>1") }
                Button("取消", role: .cancel) {}
            }
            .onAppear { if tv.connected { tv.sendRaw("136>>"); tv.sendRaw("140>>") } }
        }
    }

    private func topBtn(_ icon: String, _ title: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(.ultraThinMaterial).frame(width: 52, height: 52)
                    Image(systemName: icon).foregroundStyle(color).font(.system(size: 20))
                }
                Text(title).font(.caption2).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
    private func circleBtn(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 19))
                .frame(width: 56, height: 56)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
    }

    private var dpad: some View {
        ZStack {
            Circle().fill(.ultraThinMaterial).frame(width: 280, height: 280)
            VStack {
                RepeatButton { tv.key(11) } label: {
                    Image(systemName: "chevron.up").font(.title2.bold()).frame(width: 90, height: 64)
                }
                Spacer()
                RepeatButton { tv.key(12) } label: {
                    Image(systemName: "chevron.down").font(.title2.bold()).frame(width: 90, height: 64)
                }
            }
            .frame(height: 280)
            HStack {
                RepeatButton { tv.key(13) } label: {
                    Image(systemName: "chevron.left").font(.title2.bold()).frame(width: 64, height: 90)
                }
                Spacer()
                RepeatButton { tv.key(14) } label: {
                    Image(systemName: "chevron.right").font(.title2.bold()).frame(width: 64, height: 90)
                }
            }
            .frame(width: 280)
            Button { tv.key(15) } label: {
                Text("OK").font(.title3.bold())
                    .frame(width: 104, height: 104)
                    .background(.thinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
    }

    private func touchArea(height: CGFloat) -> some View {
        ZStack {
            TouchPad(onSwipe: { dx, dy in
                tv.sendRaw("151>>\(dx)>>\(dy)")
                if abs(dx) > abs(dy), abs(dx) > 28 { tv.key(dx > 0 ? 14 : 13) }
                else if abs(dy) > 28 { tv.key(dy > 0 ? 12 : 11) }
            }, onTap: { tv.key(15) }, onTwoFingerTap: { tv.key(16) })
            VStack(spacing: 6) {
                Image(systemName: "hand.draw").font(.largeTitle).foregroundStyle(.secondary)
                Text("滑动移动 · 点按 OK · 双指点按返回").font(.footnote).foregroundStyle(.secondary)
            }
            .allowsHitTesting(false)
        }
        .frame(height: height)
    }

    // MARK: 我的
    @State private var manualIP = ""
    @State private var showDiag = false

    private var myPage: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    deviceCard
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("设备信息").font(.headline)
                            infoRow("型号", tv.model)
                            infoRow("固件", tv.firmware)
                            infoRow("版本", tv.version)
                            infoRow("IP", tv.tvIP)
                            infoRow("MAC", tv.macMasked)
                            infoRow("序列号", tv.serialMasked)
                            infoRow("存储", tv.storageText)
                            HStack(spacing: 12) {
                                Button { tv.wakeOnLAN() } label: {
                                    Label("WOL 开机", systemImage: "power.circle.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                Button("刷新存储") { tv.send("239>>1") }.buttonStyle(.bordered)
                                if tv.connected {
                                    Button("断开", role: .destructive) { tv.disconnect() }.buttonStyle(.bordered)
                                }
                            }
                        }
                        .padding(16)
                    }
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("手动连接").font(.headline)
                            HStack {
                                TextField("电视 IP，如 192.168.1.20", text: $manualIP)
                                    .textFieldStyle(.roundedBorder)
                                    .keyboardType(.numbersAndPunctuation)
                                    .autocorrectionDisabled()
                                Button("连接") { tv.connect(ip: manualIP) }
                                    .buttonStyle(.borderedProminent)
                            }
                            Button(tv.scanning ? "扫描中…" : "搜索局域网电视") {
                                if !tv.scanning { tv.scan() }
                            }
                            .buttonStyle(.bordered)
                            ForEach(tv.found) { f in
                                Button { tv.connect(ip: f.ip) } label: {
                                    HStack {
                                        Image(systemName: "tv")
                                        Text(f.model); Spacer(); Text(f.ip).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                    GlassCard {
                        DisclosureGroup(isExpanded: $showDiag) {
                            ScrollView {
                                Text(tv.diag.isEmpty ? "暂无日志" : tv.diag.joined(separator: "\n"))
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(height: 260)
                        } label: {
                            Text("诊断日志").font(.headline)
                        }
                        .padding(16)
                    }
                    Text("小智多屏 1.0（1）· 无广告 · 只连局域网电视")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
            .background(bg)
            .navigationTitle("我的")
        }
    }

    private func infoRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundStyle(.secondary)
            Spacer()
            Text(v.isEmpty ? "—" : v).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

// MARK: - 设备搜索
struct DeviceSheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    @State private var manualIP = ""
    var body: some View {
        NavigationStack {
            List {
                if tv.connected {
                    Section("当前") {
                        HStack {
                            Circle().fill(Color.green).frame(width: 9, height: 9)
                            VStack(alignment: .leading) {
                                Text(tv.model.isEmpty ? "电视" : tv.model)
                                Text(tv.tvIP).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("断开", role: .destructive) { tv.disconnect() }
                        }
                    }
                }
                Section("局域网搜索") {
                    Button(tv.scanning ? "扫描中…（约5秒）" : "开始搜索") { tv.scan() }
                        .disabled(tv.scanning)
                    ForEach(tv.found) { f in
                        Button {
                            tv.connect(ip: f.ip); dismiss()
                        } label: {
                            HStack {
                                Image(systemName: "tv.fill").foregroundStyle(.blue)
                                VStack(alignment: .leading) {
                                    Text(f.model).foregroundStyle(.primary)
                                    Text(f.ip).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section("手动填 IP") {
                    HStack {
                        TextField("192.168.1.20", text: $manualIP)
                            .keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
                        Button("连接") { tv.connect(ip: manualIP); dismiss() }
                    }
                    Text("电视 IP 在电视 设置 → 网络 里看。手机和电视要连同一 WiFi。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("选择电视")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
            .onAppear { if !tv.connected, !tv.scanning { tv.scan() } }
            .onDisappear { tv.stopScan() }
        }
    }
}

// MARK: - 截屏
struct ScreenshotSheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    @State private var image: UIImage?
    @State private var showShare = false
    @State private var note = "加载中…"
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                } else {
                    ProgressView(note).frame(maxWidth: .infinity, minHeight: 220)
                }
                HStack(spacing: 12) {
                    Button {
                        if let image {
                            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                            note = "已保存到相册"
                        }
                    } label: { Label("保存相册", systemImage: "square.and.arrow.down") }
                    .buttonStyle(.borderedProminent).disabled(image == nil)
                    Button { showShare = true } label: { Label("分享", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.bordered).disabled(image == nil)
                }
                if image != nil, note != "加载中…" { Text(note).font(.footnote).foregroundStyle(.secondary) }
                Spacer()
            }
            .padding()
            .navigationTitle("电视截屏")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
            .sheet(isPresented: $showShare) {
                if let image { ShareSheet(items: [image]) }
            }
            .task {
                guard let s = tv.screenshotURL, let url = URL(string: s) else { note = "截屏地址为空"; return }
                do {
                    let (data, _) = try await URLSession.shared.data(from: url)
                    if let img = UIImage(data: data) { image = img; note = "" }
                    else { note = "截屏图片解不开（\(data.count) 字节）" }
                } catch {
                    note = "下载截屏失败：\(error.localizedDescription)"
                }
            }
        }
    }
}

// MARK: - 应用管理
struct AppsSheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    @State private var search = ""
    @State private var uninstallTarget: TVApp?
    var filtered: [TVApp] {
        search.isEmpty ? tv.apps : tv.apps.filter { $0.name.contains(search) || $0.package.contains(search) }
    }
    var body: some View {
        NavigationStack {
            List {
                if !tv.storageText.isEmpty {
                    Section { Text("存储：\(tv.storageText)").font(.footnote).foregroundStyle(.secondary) }
                }
                Section {
                    if tv.appsLoading {
                        HStack { ProgressView(); Text("加载应用列表…") }
                    } else if tv.apps.isEmpty {
                        Text("暂无应用，点右上角刷新").foregroundStyle(.secondary)
                    }
                    ForEach(filtered) { app in
                        HStack(spacing: 12) {
                            AsyncImage(url: URL(string: app.iconURL)) { phase in
                                if let img = phase.image { img.resizable().scaledToFit() }
                                else { Image(systemName: "app.fill").foregroundStyle(.secondary) }
                            }
                            .frame(width: 42, height: 42)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name)
                                Text("\(app.package)\(app.versionName.isEmpty ? "" : " · \(app.versionName)")\(app.isSystem ? " · 系统" : "")")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Button("启动") { tv.send("223>>OPEN>>\(app.package)") }
                                .buttonStyle(.bordered).font(.footnote)
                            Button(role: .destructive) { uninstallTarget = app } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "搜应用")
            .navigationTitle("电视应用")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { tv.loadApps(); tv.send("239>>1") } label: { Image(systemName: "arrow.clockwise") }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
            .confirmationDialog("卸载「\(uninstallTarget?.name ?? "")」？",
                                isPresented: Binding(get: { uninstallTarget != nil },
                                                     set: { if !$0 { uninstallTarget = nil } }),
                                titleVisibility: .visible) {
                Button("卸载", role: .destructive) {
                    if let a = uninstallTarget { tv.send("223>>UNINSTALL>>\(a.package)>>\(a.name)") }
                    uninstallTarget = nil
                }
                Button("取消", role: .cancel) { uninstallTarget = nil }
            }
            .onAppear { if tv.apps.isEmpty { tv.loadApps() }; tv.send("239>>1") }
        }
    }
}

// MARK: - 应用推送
struct InstallSheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    @State private var showImporter = false
    @State private var apkURL: URL?
    @AppStorage("pushPackage") private var package = ""
    @AppStorage("pushName") private var name = ""
    @AppStorage("pushVersionCode") private var versionCode = "1"
    var body: some View {
        NavigationStack {
            Form {
                Section("APK 文件") {
                    Button(apkURL == nil ? "选择 APK" : (apkURL?.lastPathComponent ?? "已选")) { showImporter = true }
                }
                Section("应用信息（手填，记住上次）") {
                    TextField("包名，如 com.example.app", text: $package)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("应用名", text: $name)
                    TextField("versionCode", text: $versionCode).keyboardType(.numberPad)
                }
                Section {
                    Button("推送到电视安装") {
                        guard let apkURL else { tv.setStatus("先选 APK"); return }
                        guard !package.isEmpty, !name.isEmpty else { tv.setStatus("包名和应用名要填"); return }
                        tv.pushAPK(file: apkURL, package: package, name: name, versionCode: versionCode)
                    }
                    .disabled(apkURL == nil)
                    if !tv.installStatus.isEmpty {
                        Text(tv.installStatus).font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("推送后电视屏幕会弹「多屏互动：正在发起应用推送」，用遥控器点同意。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("应用推送")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [UTType(filenameExtension: "apk") ?? .data]) { result in
                switch result {
                case .success(let url): apkURL = url
                case .failure(let e): tv.setStatus("选 APK 失败：\(e.localizedDescription)")
                }
            }
        }
    }
}

// MARK: - 远程控制 / 历史 / 链接
struct TouchpadSheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    TouchPad(onSwipe: { dx, dy in
                        tv.sendRaw("151>>\(dx)>>\(dy)")
                        if abs(dx) > abs(dy), abs(dx) > 28 { tv.key(dx > 0 ? 14 : 13) }
                        else if abs(dy) > 28 { tv.key(dy > 0 ? 12 : 11) }
                    }, onTap: { tv.key(15) }, onTwoFingerTap: { tv.key(16) })
                    VStack(spacing: 6) {
                        Image(systemName: "hand.draw").font(.largeTitle).foregroundStyle(.secondary)
                        Text("滑动移动 · 点按 OK · 双指点按返回").font(.footnote).foregroundStyle(.secondary)
                    }
                    .allowsHitTesting(false)
                }
                .frame(maxHeight: .infinity)
                HStack(spacing: 12) {
                    Button("主页") { tv.key(19) }.buttonStyle(.bordered)
                    Button("返回") { tv.key(16) }.buttonStyle(.bordered)
                    Button("菜单") { tv.key(18) }.buttonStyle(.bordered)
                }
            }
            .padding()
            .navigationTitle("远程控制")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        }
    }
}

struct HistorySheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                Text(tv.historyText.isEmpty ? "暂无" : tv.historyText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .textSelection(.enabled)
            }
            .navigationTitle("历史记录")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        }
    }
}

struct LinkCastSheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    @State private var link = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("视频直链（替代网盘投屏）") {
                    TextField("https://…/video.mp4", text: $link, axis: .vertical)
                        .lineLimit(2...4).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("投到电视") {
                        let u = link.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard u.hasPrefix("http") else { tv.setStatus("链接要以 http 开头"); return }
                        tv.castVideo(url: u, title: URL(string: u)?.lastPathComponent ?? "视频")
                        dismiss()
                    }
                }
            }
            .navigationTitle("链接投屏")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        }
    }
}
