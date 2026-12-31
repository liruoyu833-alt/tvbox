import SwiftUI
import Combine
import PhotosUI
import AVKit
import UniformTypeIdentifiers
import UIKit

// MARK: - NOCTRA 风主题
enum NT {
    static func pageBG(_ s: ColorScheme) -> Color {
        s == .dark ? .black : Color(red: 0.949, green: 0.949, blue: 0.965)
    }
    static func cardGradient(_ s: ColorScheme) -> LinearGradient {
        if s == .dark {
            return LinearGradient(colors: [Color(red: 0.145, green: 0.145, blue: 0.173),
                                           Color(red: 0.090, green: 0.090, blue: 0.110)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(colors: [.white, Color(red: 0.969, green: 0.969, blue: 0.980)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    static func cardStroke(_ s: ColorScheme) -> Color {
        s == .dark ? .white.opacity(0.09) : .black.opacity(0.06)
    }
    static func insetBG(_ s: ColorScheme) -> Color {
        s == .dark ? .black.opacity(0.45) : .black.opacity(0.05)
    }
    static func chipBG(_ s: ColorScheme) -> Color {
        s == .dark ? .white.opacity(0.08) : .black.opacity(0.05)
    }
    static let spark = Color(red: 0.10, green: 0.85, blue: 0.75)
}

struct NoctraCard<Content: View>: View {
    @Environment(\.colorScheme) var scheme
    var radius: CGFloat = 28
    @ViewBuilder var content: Content
    var body: some View {
        content
            .background(NT.cardGradient(scheme),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(NT.cardStroke(scheme), lineWidth: 1))
    }
}

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 艺术字标题：超粗圆体 + 轻微斜切 + 青绿星点
struct ArtTitle: View {
    let text: String
    var size: CGFloat = 38
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Text(text)
                .font(.system(size: size, weight: .black, design: .rounded))
                .tracking(-0.5)
                .lineLimit(1)
                .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.08, d: 1, tx: 0, ty: 0))
                .padding(.trailing, size * 0.42)
            Image(systemName: "sparkle")
                .font(.system(size: size * 0.34, weight: .bold))
                .foregroundStyle(NT.spark)
                .offset(x: 2, y: size * 0.52)
        }
    }
}

struct FeatureButton: View {
    let icon: String
    let title: String
    let colors: [Color]
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 52, height: 52)
                    Image(systemName: icon).font(.system(size: 21, weight: .semibold)).foregroundStyle(.white)
                }
                Text(title)
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(.primary)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 88)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .background(NoctraCard { Color.clear })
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

/// 触屏板：滑动=方向+鼠标位移，点按=OK，双指点按=返回（背景透明，外层卡负责底色）
struct TouchPad: UIViewRepresentable {
    var onSwipe: (Int, Int) -> Void
    var onTap: () -> Void
    var onTwoFingerTap: () -> Void
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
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
    @Environment(\.colorScheme) var scheme
    @State private var tab = 0
    @State private var sheet: ActiveSheet?
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var importerKind = ""
    @State private var showImporter = false

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $tab) {
                homePage.tag(0).toolbar(.hidden, for: .tabBar)
                castPage.tag(1).toolbar(.hidden, for: .tabBar)
                remotePage.tag(2).toolbar(.hidden, for: .tabBar)
                myPage.tag(3).toolbar(.hidden, for: .tabBar)
            }
            tabBar
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
        }
        .background(NT.pageBG(scheme).ignoresSafeArea())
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

    // 悬浮胶囊 Tab：高68，四等分，选中胶囊底
    private var tabBar: some View {
        HStack(spacing: 0) {
            tabItem(0, "house.fill", "首页")
            tabItem(1, "play.rectangle.fill", "影视投屏")
            tabItem(2, "dot.radiowaves.left.and.right", "遥控器")
            tabItem(3, "person.crop.circle.fill", "我的")
        }
        .padding(6)
        .background(NT.cardGradient(scheme), in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(NT.cardStroke(scheme), lineWidth: 1))
        .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.15), radius: 18, y: 6)
    }
    private func tabItem(_ idx: Int, _ icon: String, _ title: String) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { tab = idx } } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(tab == idx ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(tab == idx ? NT.chipBG(scheme) : Color.clear,
                        in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// 每栏顶部：艺术字标题 + 连接状态玻璃胶囊
    private func pageHeader(_ title: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ArtTitle(text: title)
            Spacer(minLength: 0)
            Button { sheet = .devices } label: {
                HStack(spacing: 7) {
                    Circle().fill(tv.connected ? Color.green : Color.gray).frame(width: 8, height: 8)
                    Text(tv.connected ? "已连接" : (tv.connecting ? "连接中" : "未连接"))
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary)
                }
                .padding(.horizontal, 16)
                .frame(height: 42)
                .background(NT.cardGradient(scheme), in: Capsule(style: .continuous))
                .overlay(Capsule(style: .continuous).strokeBorder(NT.cardStroke(scheme), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .frame(height: 56)
    }

    private var statusLine: some View {
        Group {
            if !tv.status.isEmpty {
                Text(tv.status).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: 首页
    private var homePage: some View {
        ScrollView {
            VStack(spacing: 14) {
                pageHeader("小智多屏")
                deviceCard
                statusLine
                SectionLabel(text: "常用功能")
                // 两列等宽：(400-12)/2=194，卡高88
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    mirrorButton
                    FeatureButton(icon: "photo.on.rectangle.angled", title: "图片视频投屏", colors: [.blue, .cyan]) {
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
                    FeatureButton(icon: "tray.and.arrow.up.fill", title: "应用推送", colors: [.blue, .purple]) {
                        if tv.require() { sheet = .install }
                    }
                    FeatureButton(icon: "square.grid.2x2.fill", title: "电视应用管理", colors: [.teal, .green]) {
                        if tv.require() { sheet = .apps }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 110)
        }
        .background(NT.pageBG(scheme))
    }

    private var mirrorButton: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(LinearGradient(colors: [.pink, .red], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 52, height: 52)
                Image(systemName: "iphone.radiowaves.left.and.right").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("手机镜像").font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                Text("AirPlay").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            AirPlayButton().frame(width: 30, height: 30)
        }
        .padding(.horizontal, 14)
        .frame(height: 88)
        .frame(maxWidth: .infinity)
        .background(NoctraCard { Color.clear })
    }

    private var deviceCard: some View {
        Button { sheet = .devices } label: {
            NoctraCard {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().fill(LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 56, height: 56)
                        Image(systemName: "tv.fill").foregroundStyle(.white).font(.system(size: 24))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle().fill(tv.connected ? Color.green : Color.gray).frame(width: 9, height: 9)
                            Text(tv.connected ? (tv.model.isEmpty ? "电视" : tv.model) : (tv.connecting ? "连接中…" : "未连接电视"))
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(.primary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        Text(tv.connected ? tv.tvIP : "点按搜索 / 切换电视")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                }
                .padding(18)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: 影视投屏
    @State private var castLink = ""
    @State private var seekValue: Double = 0
    @State private var seeking = false
    private let pollTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private var playStateCN: String {
        switch tv.playState {
        case "STOPPED": return "已停止"
        case "PLAYING": return "播放中"
        case "PAUSED_PLAYBACK": return "已暂停"
        case "TRANSITIONING": return "加载中"
        case "": return ""
        default: return tv.playState
        }
    }

    private var castPage: some View {
        ScrollView {
            VStack(spacing: 14) {
                pageHeader("影视投屏")
                deviceCard
                SectionLabel(text: "链接投屏")
                NoctraCard {
                    VStack(spacing: 12) {
                        TextField("粘贴视频直链 https://…", text: $castLink, axis: .vertical)
                            .lineLimit(2...4)
                            .padding(14)
                            .background(NT.insetBG(scheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Button {
                            let u = castLink.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard u.hasPrefix("http") else { tv.setStatus("链接要以 http 开头"); return }
                            let title = URL(string: u)?.lastPathComponent ?? "视频"
                            tv.castVideo(url: u, title: title)
                        } label: {
                            Label("投到电视", systemImage: "play.tv.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(maxWidth: .infinity).frame(height: 52)
                                .background(Color.blue, in: Capsule(style: .continuous))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        Button {
                            if tv.require() { showPhotoPicker = true }
                        } label: {
                            Label("选手机里的视频/图片", systemImage: "photo.on.rectangle")
                                .font(.system(size: 16, weight: .medium))
                                .frame(maxWidth: .infinity).frame(height: 52)
                                .background(NT.chipBG(scheme), in: Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(18)
                }
                SectionLabel(text: "播放控制")
                NoctraCard {
                    VStack(spacing: 16) {
                        Text(playStateCN.isEmpty ? "未投屏" : playStateCN)
                            .font(.system(size: 17, weight: .semibold))
                        HStack(spacing: 10) {
                            Text(fmtTime(seeking ? seekValue : tv.playPosition))
                                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            Slider(value: Binding(get: { seeking ? seekValue : tv.playPosition },
                                                  set: { seekValue = $0 }),
                                   in: 0...max(tv.playDuration, 1)) { editing in
                                seeking = editing
                                if !editing, tv.require() {
                                    tv.send("132>>\(Int(seekValue * 1000))")
                                }
                            }
                            Text(fmtTime(tv.playDuration))
                                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 16) {
                            controlBtn("pause.fill", "暂停") { tv.send("135>>") }
                            controlBtn("play.fill", "恢复") { tv.send("134>>") }
                            controlBtn("stop.fill", "停止") { tv.send("129>>"); tv.hasCast = false }
                        }
                    }
                    .padding(18)
                }
                statusLine
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 110)
        }
        .background(NT.pageBG(scheme))
        .onReceive(pollTimer) { _ in
            guard tv.connected, tv.hasCast, tab == 1 else { return }
            tv.sendRaw("141>>"); tv.sendRaw("142>>"); tv.sendRaw("139>>")
        }
    }

    private func fmtTime(_ s: Double) -> String {
        guard s.isFinite, s >= 0 else { return "0:00" }
        let t = Int(s)
        return String(format: "%d:%02d", t / 60, t % 60)
    }
    private func controlBtn(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold))
                Text(title).font(.caption)
            }
            .foregroundStyle(.primary)
            .frame(width: 76, height: 62)
            .background(NT.chipBG(scheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
    @State private var showVolumeBar = false
    @State private var volValue: Double = 20
    @State private var volEditing = false
    @State private var volHideTimer: Timer?
    @State private var volLastSent = Date.distantPast

    private var remotePage: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(spacing: 18) {
                    pageHeader("遥控器")
                    modeSegment
                    topFive
                    if remoteMode == 0 {
                        dpad
                    } else {
                        touchArea(height: 330)
                    }
                    keyGroup
                    if showNumbers { numberPad }
                    keyboardCard
                    statusLine
                }
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 110)
            }
            if showVolumeBar {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { hideVolumeBar() }
                volumeBar
                    .padding(.horizontal, 20)
                    .padding(.bottom, 104)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(NT.pageBG(scheme))
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showVolumeBar)
        .confirmationDialog("确认按电源键？电视会待机/唤醒", isPresented: $confirmPower, titleVisibility: .visible) {
            Button("电源", role: .destructive) { tv.key(20) }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("确认深度清理电视？", isPresented: $confirmClean, titleVisibility: .visible) {
            Button("清理", role: .destructive) { tv.send("247>>1") }
            Button("取消", role: .cancel) {}
        }
        .onAppear { if tv.connected { tv.sendRaw("136>>"); tv.sendRaw("140>>") } }
        .onChange(of: tv.volume) { _, v in
            if !volEditing { volValue = v }
        }
    }

    // 胶囊分段：高48，内两等分
    private var modeSegment: some View {
        HStack(spacing: 0) {
            segmentBtn(0, "按键遥控")
            segmentBtn(1, "触屏遥控")
        }
        .padding(4)
        .background(NT.cardGradient(scheme), in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(NT.cardStroke(scheme), lineWidth: 1))
    }
    private func segmentBtn(_ idx: Int, _ title: String) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { remoteMode = idx } } label: {
            Text(title).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(remoteMode == idx ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(remoteMode == idx ? NT.chipBG(scheme) : Color.clear,
                            in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // 五功能：内容宽400，每格80，圆钮56居中
    private var topFive: some View {
        HStack(spacing: 0) {
            topBtn("power", "电源", .red) { if tv.require() { confirmPower = true } }
            topBtn("camera.viewfinder", "屏幕截图", .blue) { if tv.require() { tv.send("225>>") } }
            topBtn("clock.arrow.circlepath", "历史记录", .purple) { if tv.require() { tv.send("246>>") } }
            topBtn("keyboard", "键盘输入", .teal) { tv.setStatus("键盘输入框在遥控器页下方") }
            topBtn("trash", "深度清理", .orange) { if tv.require() { confirmClean = true } }
        }
    }
    private func topBtn(_ icon: String, _ title: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    Circle().fill(NT.cardGradient(scheme)).frame(width: 56, height: 56)
                    Circle().strokeBorder(NT.cardStroke(scheme), lineWidth: 1).frame(width: 56, height: 56)
                    Image(systemName: icon).foregroundStyle(color).font(.system(size: 21, weight: .medium))
                }
                Text(title).font(.system(size: 12)).foregroundStyle(.primary).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    // 方向圆盘：直径330居中，OK 125同心(38%)，箭头距圆心114
    private var dpad: some View {
        GeometryReader { geo in
            let d = min(geo.size.width - 70, 330)
            let ok = d * 0.38
            let r = (d / 2 + ok / 2) / 2
            ZStack {
                Circle().fill(NT.cardGradient(scheme))
                    .frame(width: d, height: d)
                Circle().strokeBorder(NT.cardStroke(scheme), lineWidth: 1)
                    .frame(width: d, height: d)
                Circle().strokeBorder(NT.cardStroke(scheme), lineWidth: 1)
                    .frame(width: ok + 18, height: ok + 18)
                dpadArrow("chevron.up", 11).offset(y: -r)
                dpadArrow("chevron.down", 12).offset(y: r)
                dpadArrow("chevron.left", 13).offset(x: -r)
                dpadArrow("chevron.right", 14).offset(x: r)
                Button { tv.key(15) } label: {
                    Text("OK").font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: ok, height: ok)
                        .background(NT.chipBG(scheme), in: Circle())
                        .overlay(Circle().strokeBorder(NT.cardStroke(scheme), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .frame(width: geo.size.width, height: d)
        }
        .frame(height: 330)
    }
    private func dpadArrow(_ icon: String, _ code: Int) -> some View {
        RepeatButton { tv.key(code) } label: {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .bold)).foregroundStyle(.primary)
                .frame(width: 84, height: 84)
        }
    }

    // 按键组：音量胶囊64 + 间隔16 + 右3列(72*3+16*2=248) = 328，内容宽400内左右各36
    private var keyGroup: some View {
        HStack(spacing: 16) {
            VStack(spacing: 0) {
                RepeatButton(interval: 0.2) { tv.key(21) } label: {
                    Image(systemName: "speaker.wave.3.fill").font(.system(size: 19))
                        .frame(width: 64, height: 56)
                }
                Button { toggleVolumeBar() } label: {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .frame(width: 64, height: 40)
                }
                .buttonStyle(.plain)
                RepeatButton(interval: 0.2) { tv.key(22) } label: {
                    Image(systemName: "speaker.wave.1.fill").font(.system(size: 19))
                        .frame(width: 64, height: 56)
                }
            }
            .foregroundStyle(.primary)
            .frame(width: 64, height: 152)
            .background(NT.cardGradient(scheme), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(NT.cardStroke(scheme), lineWidth: 1))

            VStack(spacing: 16) {
                HStack(spacing: 16) {
                    circleBtn("house.fill") { tv.key(19) }
                    circleBtn("arrow.uturn.backward") { tv.key(16) }
                    circleBtn("line.3.horizontal") { tv.key(18) }
                }
                HStack(spacing: 16) {
                    circleBtn(tv.muted ? "speaker.slash.fill" : "speaker.fill") {
                        tv.send("131>>\(tv.muted ? "false" : "true")")
                    }
                    circleBtn("rectangle.on.rectangle") { tv.key(29) }
                    circleBtn("number") { withAnimation { showNumbers.toggle() } }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
    private func circleBtn(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 21, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 72, height: 72)
                .background(NT.cardGradient(scheme), in: Circle())
                .overlay(Circle().strokeBorder(NT.cardStroke(scheme), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // 浮动音量条：点喇叭弹出，滑动调音，3秒无操作收起
    private var volumeBar: some View {
        HStack(spacing: 14) {
            Image(systemName: volValue <= 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 19)).frame(width: 26)
            Slider(value: $volValue, in: 0...100) { editing in
                volEditing = editing
                if editing {
                    volHideTimer?.invalidate()
                } else {
                    tv.send("130>>\(Int(volValue))")
                    scheduleVolumeHide()
                }
            }
            .onChange(of: volValue) { _, v in
                guard volEditing else { return }
                let now = Date()
                if now.timeIntervalSince(volLastSent) > 0.15 {
                    volLastSent = now
                    tv.sendRaw("130>>\(Int(v))")
                }
            }
            Text("\(Int(volValue))")
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .frame(width: 40, alignment: .trailing)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 22)
        .frame(height: 68)
        .background(NT.cardGradient(scheme), in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(NT.cardStroke(scheme), lineWidth: 1))
        .shadow(color: .black.opacity(scheme == .dark ? 0.55 : 0.18), radius: 20, y: 8)
    }
    private func toggleVolumeBar() {
        if showVolumeBar { hideVolumeBar(); return }
        guard tv.require() else { return }
        volValue = tv.volume
        tv.sendRaw("136>>")
        withAnimation { showVolumeBar = true }
        scheduleVolumeHide()
    }
    private func scheduleVolumeHide() {
        volHideTimer?.invalidate()
        volHideTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { _ in
            Task { @MainActor in hideVolumeBar() }
        }
    }
    private func hideVolumeBar() {
        volHideTimer?.invalidate(); volHideTimer = nil
        withAnimation { showVolumeBar = false }
    }

    private var numberPad: some View {
        NoctraCard {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
                ForEach(1...9, id: \.self) { n in
                    Button("\(n)") { tv.key(n) }
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background(NT.chipBG(scheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                Button("0") { tv.key(10) }
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .background(NT.chipBG(scheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.primary)
            .padding(16)
        }
    }

    private var keyboardCard: some View {
        NoctraCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("键盘输入").font(.system(size: 16, weight: .semibold))
                HStack(spacing: 10) {
                    TextField("输入文字发到电视", text: $keyboardText)
                        .padding(.horizontal, 14).frame(height: 48)
                        .background(NT.insetBG(scheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    sendBtn {
                        guard tv.require(), !keyboardText.isEmpty else { return }
                        tv.send("155>>\(keyboardText)")
                        keyboardText = ""
                    }
                }
                Button("请求电视弹出键盘") { tv.send("249") }
                    .font(.footnote).foregroundStyle(.blue)
                Divider()
                Text("语音指令（可用键盘麦克风听写）").font(.system(size: 16, weight: .semibold))
                HStack(spacing: 10) {
                    TextField("例如：打开爱奇艺", text: $voiceText)
                        .padding(.horizontal, 14).frame(height: 48)
                        .background(NT.insetBG(scheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    sendBtn {
                        guard tv.require(), !voiceText.isEmpty else { return }
                        tv.send("233pcm_text>>6>>\(voiceText)")
                        voiceText = ""
                    }
                }
            }
            .padding(18)
        }
    }
    private func sendBtn(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("发送").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 68, height: 48)
                .background(Color.blue, in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func touchArea(height: CGFloat) -> some View {
        NoctraCard {
            ZStack {
                TouchPad(onSwipe: { dx, dy in
                    tv.sendRaw("151>>\(dx)>>\(dy)")
                    if abs(dx) > abs(dy), abs(dx) > 28 { tv.key(dx > 0 ? 14 : 13) }
                    else if abs(dy) > 28 { tv.key(dy > 0 ? 12 : 11) }
                }, onTap: { tv.key(15) }, onTwoFingerTap: { tv.key(16) })
                VStack(spacing: 8) {
                    Image(systemName: "hand.draw").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text("滑动移动 · 点按 OK · 双指点按返回").font(.footnote).foregroundStyle(.secondary)
                }
                .allowsHitTesting(false)
            }
            .frame(height: height)
        }
    }

    // MARK: 我的
    @State private var manualIP = ""
    @State private var showDiag = false

    private var versionDisplay: String {
        tv.version.split(separator: ":").last.map(String.init) ?? tv.version
    }
    private var storageDisplay: String {
        // storageText 形如「总 64000 · 可用 48902」，数值是 MB 量级
        let nums = tv.storageText.split(whereSeparator: { !$0.isNumber && $0 != "." })
            .compactMap { Double($0) }
        guard nums.count >= 2 else { return tv.storageText }
        func gb(_ mb: Double) -> String {
            mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
        }
        return "总 \(gb(nums[0])) · 可用 \(gb(nums[1]))"
    }

    private var myPage: some View {
        ScrollView {
            VStack(spacing: 14) {
                pageHeader("我的")
                deviceCard
                SectionLabel(text: "设备信息")
                NoctraCard {
                    VStack(spacing: 0) {
                        infoRow("型号", tv.model)
                        rowDivider
                        infoRow("固件", tv.firmware)
                        rowDivider
                        infoRow("版本", versionDisplay)
                        rowDivider
                        infoRow("IP", tv.tvIP)
                        rowDivider
                        infoRow("MAC", tv.macMasked)
                        if !tv.serialMasked.isEmpty {
                            rowDivider
                            infoRow("序列号", tv.serialMasked)
                        }
                        rowDivider
                        infoRow("存储", storageDisplay)
                        HStack(spacing: 10) {
                            Button { tv.wakeOnLAN() } label: {
                                Label("WOL 开机", systemImage: "power.circle.fill")
                                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                                    .padding(.horizontal, 18).frame(height: 46)
                                    .background(Color.blue, in: Capsule(style: .continuous))
                            }
                            .buttonStyle(.plain)
                            chipBtn("刷新存储") { tv.send("239>>1") }
                            if tv.connected {
                                chipBtn("断开", color: .red) { tv.disconnect() }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.top, 14)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 8)
                }
                SectionLabel(text: "手动连接")
                NoctraCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            TextField("电视 IP，如 192.168.1.20", text: $manualIP)
                                .padding(.horizontal, 14).frame(height: 48)
                                .background(NT.insetBG(scheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .keyboardType(.numbersAndPunctuation)
                                .autocorrectionDisabled()
                            Button { tv.connect(ip: manualIP) } label: {
                                Text("连接").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                                    .frame(width: 68, height: 48)
                                    .background(Color.blue, in: Capsule(style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        chipBtn(tv.scanning ? "扫描中…" : "搜索局域网电视") {
                            if !tv.scanning { tv.scan() }
                        }
                        ForEach(tv.found) { f in
                            Button { tv.connect(ip: f.ip) } label: {
                                HStack {
                                    Image(systemName: "tv")
                                    Text(f.model); Spacer(); Text(f.ip).foregroundStyle(.secondary)
                                }
                                .foregroundStyle(.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                }
                NoctraCard {
                    DisclosureGroup(isExpanded: $showDiag) {
                        ScrollView {
                            Text(tv.diag.isEmpty ? "暂无日志" : tv.diag.joined(separator: "\n"))
                                .font(.system(size: 11, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(height: 260)
                    } label: {
                        Text("诊断日志").font(.system(size: 16, weight: .semibold)).foregroundStyle(.primary)
                    }
                    .padding(18)
                }
                Text("小智多屏 1.1（2）· 无广告 · 只连局域网电视")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 110)
        }
        .background(NT.pageBG(scheme))
    }

    private var rowDivider: some View {
        Divider().padding(.leading, 0)
    }
    private func chipBtn(_ title: String, color: Color = .primary, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(color)
                .padding(.horizontal, 18).frame(height: 46)
                .background(NT.chipBG(scheme), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }
    private func infoRow(_ k: String, _ v: String) -> some View {
        HStack(spacing: 16) {
            Text(k).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(v.isEmpty ? "—" : v)
                .multilineTextAlignment(.trailing)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .font(.system(size: 15))
        .frame(height: 44)
    }
}

// MARK: - 二级页通用头
struct SheetHeader: View {
    let title: String
    var body: some View {
        HStack {
            ArtTitle(text: title, size: 28)
            Spacer()
        }
        .frame(height: 46)
    }
}

// MARK: - 设备搜索
struct DeviceSheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var scheme
    @State private var manualIP = ""
    var body: some View {
        NavigationStack {
            List {
                Section {
                    SheetHeader(title: "选择电视")
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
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
            .scrollContentBackground(.hidden)
            .background(NT.pageBG(scheme))
            .navigationBarTitleDisplayMode(.inline)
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
    @Environment(\.colorScheme) var scheme
    @State private var image: UIImage?
    @State private var showShare = false
    @State private var note = "加载中…"
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                SheetHeader(title: "电视截屏")
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                } else {
                    NoctraCard {
                        ProgressView(note).frame(maxWidth: .infinity, minHeight: 220)
                    }
                }
                HStack(spacing: 12) {
                    Button {
                        if let image {
                            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                            note = "已保存到相册"
                        }
                    } label: {
                        Label("保存相册", systemImage: "square.and.arrow.down")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 20).frame(height: 48)
                            .background(Color.blue, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain).disabled(image == nil)
                    Button { showShare = true } label: {
                        Label("分享", systemImage: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(.primary)
                            .padding(.horizontal, 20).frame(height: 48)
                            .background(NT.chipBG(scheme), in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain).disabled(image == nil)
                }
                if image != nil, note != "加载中…" { Text(note).font(.footnote).foregroundStyle(.secondary) }
                Spacer()
            }
            .padding(.horizontal, 20).padding(.top, 8)
            .background(NT.pageBG(scheme))
            .navigationBarTitleDisplayMode(.inline)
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
    @Environment(\.colorScheme) var scheme
    @State private var search = ""
    @State private var uninstallTarget: TVApp?
    var filtered: [TVApp] {
        search.isEmpty ? tv.apps : tv.apps.filter { $0.name.contains(search) || $0.package.contains(search) }
    }
    private var storageDisplay: String {
        let nums = tv.storageText.split(whereSeparator: { !$0.isNumber && $0 != "." })
            .compactMap { Double($0) }
        guard nums.count >= 2 else { return tv.storageText }
        func gb(_ mb: Double) -> String {
            mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
        }
        return "总 \(gb(nums[0])) · 可用 \(gb(nums[1]))"
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    SheetHeader(title: "电视应用")
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
                if !tv.storageText.isEmpty {
                    Section { Text("存储：\(storageDisplay)").font(.footnote).foregroundStyle(.secondary) }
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
            .scrollContentBackground(.hidden)
            .background(NT.pageBG(scheme))
            .searchable(text: $search, prompt: "搜应用")
            .navigationBarTitleDisplayMode(.inline)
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
    @Environment(\.colorScheme) var scheme
    @State private var showImporter = false
    @State private var apkURL: URL?
    @AppStorage("pushPackage") private var package = ""
    @AppStorage("pushName") private var name = ""
    @AppStorage("pushVersionCode") private var versionCode = "1"
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SheetHeader(title: "应用推送")
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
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
            .scrollContentBackground(.hidden)
            .background(NT.pageBG(scheme))
            .navigationBarTitleDisplayMode(.inline)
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
    @Environment(\.colorScheme) var scheme
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                SheetHeader(title: "远程控制")
                NoctraCard {
                    ZStack {
                        TouchPad(onSwipe: { dx, dy in
                            tv.sendRaw("151>>\(dx)>>\(dy)")
                            if abs(dx) > abs(dy), abs(dx) > 28 { tv.key(dx > 0 ? 14 : 13) }
                            else if abs(dy) > 28 { tv.key(dy > 0 ? 12 : 11) }
                        }, onTap: { tv.key(15) }, onTwoFingerTap: { tv.key(16) })
                        VStack(spacing: 8) {
                            Image(systemName: "hand.draw").font(.system(size: 40)).foregroundStyle(.secondary)
                            Text("滑动移动 · 点按 OK · 双指点按返回").font(.footnote).foregroundStyle(.secondary)
                        }
                        .allowsHitTesting(false)
                    }
                    .frame(maxHeight: .infinity)
                }
                HStack(spacing: 12) {
                    sheetChip("主页") { tv.key(19) }
                    sheetChip("返回") { tv.key(16) }
                    sheetChip("菜单") { tv.key(18) }
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 16)
            .background(NT.pageBG(scheme))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        }
    }
    private func sheetChip(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(.primary)
                .padding(.horizontal, 24).frame(height: 48)
                .background(NT.chipBG(scheme), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct HistorySheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var scheme
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SheetHeader(title: "历史记录")
                    NoctraCard {
                        Text(tv.historyText.isEmpty ? "暂无" : tv.historyText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                            .textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 8)
            }
            .background(NT.pageBG(scheme))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        }
    }
}

struct LinkCastSheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var scheme
    @State private var link = ""
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SheetHeader(title: "链接投屏")
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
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
            .scrollContentBackground(.hidden)
            .background(NT.pageBG(scheme))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        }
    }
}
