import SwiftUI
import Combine
import PhotosUI
import AVKit
import UniformTypeIdentifiers
import UIKit

// MARK: - 背景预设
enum BgPreset: String, CaseIterable, Identifiable {
    case black, nebula, violet, aurora, sunset, cloud
    var id: String { rawValue }
    var title: String {
        switch self {
        case .black: return "纯黑"
        case .nebula: return "深蓝星云"
        case .violet: return "紫夜"
        case .aurora: return "青绿极光"
        case .sunset: return "暖橙落日"
        case .cloud: return "浅色云雾"
        }
    }
    var isLight: Bool { self == .cloud }
    var base: Color {
        switch self {
        case .black: return .black
        case .nebula: return Color(red: 0.02, green: 0.04, blue: 0.12)
        case .violet: return Color(red: 0.07, green: 0.02, blue: 0.14)
        case .aurora: return Color(red: 0.01, green: 0.08, blue: 0.09)
        case .sunset: return Color(red: 0.12, green: 0.04, blue: 0.03)
        case .cloud: return Color(red: 0.93, green: 0.95, blue: 0.98)
        }
    }
    var glows: [Color] {
        switch self {
        case .black: return [.indigo, .purple, .blue]
        case .nebula: return [.blue, .cyan, .indigo]
        case .violet: return [.purple, .pink, .indigo]
        case .aurora: return [.teal, .green, .cyan]
        case .sunset: return [.orange, .pink, .red]
        case .cloud: return [.cyan, .pink, .indigo]
        }
    }
    var preview: LinearGradient {
        LinearGradient(colors: [base] + glows.map { $0.opacity(0.75) },
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// 预设背景：底色 + 大半径模糊光晕，玻璃卡透出光晕
struct PresetBackground: View {
    @AppStorage("bgPreset") private var presetRaw = BgPreset.black.rawValue
    var body: some View {
        let p = BgPreset(rawValue: presetRaw) ?? .black
        GeometryReader { geo in
            ZStack {
                p.base
                Circle().fill(p.glows[0].opacity(p.isLight ? 0.40 : 0.55))
                    .frame(width: 430, height: 430).blur(radius: 95)
                    .position(x: geo.size.width * 0.12, y: geo.size.height * 0.10)
                Circle().fill(p.glows[1].opacity(p.isLight ? 0.35 : 0.45))
                    .frame(width: 380, height: 380).blur(radius: 95)
                    .position(x: geo.size.width * 0.92, y: geo.size.height * 0.42)
                Circle().fill(p.glows[2].opacity(p.isLight ? 0.30 : 0.40))
                    .frame(width: 400, height: 400).blur(radius: 100)
                    .position(x: geo.size.width * 0.25, y: geo.size.height * 0.92)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
    }
}

/// 预设自带明暗：浅色云雾切浅色方案，其余深色，不和系统深浅打架
struct PresetScheme: ViewModifier {
    @AppStorage("bgPreset") private var presetRaw = BgPreset.black.rawValue
    func body(content: Content) -> some View {
        let p = BgPreset(rawValue: presetRaw) ?? .black
        return content.preferredColorScheme(p.isLight ? .light : .dark)
    }
}
extension View {
    func presetScheme() -> some View { modifier(PresetScheme()) }
}

// MARK: - 液态玻璃
enum NT {
    static let spark = Color(red: 0.10, green: 0.85, blue: 0.75)
    static func chipBG(_ s: ColorScheme) -> Color {
        s == .dark ? .white.opacity(0.10) : .white.opacity(0.45)
    }
    static func insetBG(_ s: ColorScheme) -> Color {
        s == .dark ? .black.opacity(0.35) : .white.opacity(0.50)
    }
    static func strokeGradient(_ s: ColorScheme) -> LinearGradient {
        LinearGradient(colors: [.white.opacity(s == .dark ? 0.38 : 0.75),
                                .white.opacity(s == .dark ? 0.06 : 0.25)],
                       startPoint: .top, endPoint: .bottom)
    }
}

extension View {
    /// 半透明材质 + 高光渐变 + 顶部亮描边 + 柔影，背景光晕透得出来
    func glass<S: InsettableShape>(in shape: S, scheme: ColorScheme) -> some View {
        self
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(LinearGradient(
                        colors: [.white.opacity(scheme == .dark ? 0.12 : 0.38),
                                 .white.opacity(scheme == .dark ? 0.02 : 0.12)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay(shape.strokeBorder(NT.strokeGradient(scheme), lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.12), radius: 16, y: 6)
    }
}

struct NoctraCard<Content: View>: View {
    @Environment(\.colorScheme) var scheme
    var radius: CGFloat = 28
    @ViewBuilder var content: Content
    var body: some View {
        content.glass(in: RoundedRectangle(cornerRadius: radius, style: .continuous), scheme: scheme)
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
    @Environment(\.colorScheme) var scheme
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
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(.plain)
        .glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), scheme: scheme)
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

// MARK: - 主界面（原生 TabView，iOS27 原生液态玻璃底栏）
struct ContentView: View {
    @EnvironmentObject var tv: TVModel
    @EnvironmentObject var car: CarModel
    @AppStorage("deviceMode") private var deviceMode = "tv"
    @Environment(\.colorScheme) var scheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = 0
    @State private var sheet: ActiveSheet?
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var importerKind = ""
    @State private var showImporter = false
    @AppStorage("bgPreset") private var presetRaw = BgPreset.black.rawValue
    @AppStorage("castKeepAlive") private var castKeepAlive = true

    var body: some View {
        ZStack {
            PresetBackground()
            VStack(spacing: 0) {
                ModeSwitchBar()
                if deviceMode == "car" {
                    CarRootView()
                } else {
                    tvTabView
                }
            }
        }
        .presetScheme()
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
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                tv.appDidEnterBackground()
                car.appDidEnterBackground()
            case .active:
                tv.appDidBecomeActive()
                if deviceMode == "car" { car.appDidBecomeActive() }
            default: break
            }
        }
        .onChange(of: deviceMode) { _, mode in
            // 后台回来时在电视模式、之后切到车机：切过来即自动重连
            if mode == "car" { car.appDidBecomeActive() }
        }
        .onChange(of: tv.screenshotTick) { _, _ in sheet = .screenshot }
        .onChange(of: tv.historyTick) { _, _ in sheet = .history }
    }

    /// 电视模式四栏（v1.4 已验证路径不动）
    private var tvTabView: some View {
        TabView(selection: $tab) {
            homePage
                .tabItem { Label("首页", systemImage: "house.fill") }.tag(0)
            castPage
                .tabItem { Label("影视投屏", systemImage: "play.rectangle.fill") }.tag(1)
            remotePage
                .tabItem { Label("遥控器", systemImage: "dot.radiowaves.left.and.right") }.tag(2)
            myPage
                .tabItem { Label("我的", systemImage: "person.crop.circle.fill") }.tag(3)
        }
        .tint(NT.spark)
    }

    private var importerTypes: [UTType] {
        switch importerKind {
        case "audio": return [.audio]
        default: return [.pdf, .plainText, .rtf, .data]
        }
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
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .glass(in: Capsule(style: .continuous), scheme: scheme)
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
        ZStack {
            PresetBackground()
            ScrollView {
                VStack(spacing: 14) {
                    pageHeader("小智多屏")
                    deviceCard
                    statusLine
                    SectionLabel(text: "常用功能")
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
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 28)
            }
        }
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
        .glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), scheme: scheme)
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
                .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: 影视投屏
    @State private var castLink = ""
    @StateObject private var castHelper = LinkCastHelper()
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
        ZStack {
            PresetBackground()
            ScrollView {
                VStack(spacing: 14) {
                    pageHeader("影视投屏")
                    deviceCard
                    SectionLabel(text: "链接投屏")
                    NoctraCard {
                        VStack(spacing: 12) {
                            TextField("粘贴直链，或抖音/快手/B站分享文字整段", text: $castLink, axis: .vertical)
                                .lineLimit(2...4)
                                .padding(14)
                                .background(NT.insetBG(scheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                            Button {
                                guard tv.require() else { return }
                                castHelper.cast(text: castLink) { r in
                                    tv.addCastHistory(title: r.title, url: r.url)
                                    tv.castVideo(url: r.url, title: r.title)
                                }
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
                            Toggle("投屏后台保活（切后台不断播）", isOn: $castKeepAlive)
                                .font(.system(size: 15))
                            LinkResolveStatusView(helper: castHelper) { original in
                                tv.castVideo(url: original, title: URL(string: original)?.lastPathComponent ?? "视频")
                            }
                            Text("支持 m3u8/mp4 直链，以及抖音、快手、B站分享链接（整段分享文字可直接粘贴，自动提取并解析直链）。链接直推电视独立播放；保活靠极低音量静音音频让心跳在后台继续发，耗电很低、不打断你听歌。投上去后可切后台随便玩手机。关掉则切后台电视可能断播。")
                                .font(.footnote).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(18)
                    }
                    if !tv.castHistory.isEmpty {
                        SectionLabel(text: "投屏历史")
                        NoctraCard {
                            VStack(spacing: 0) {
                                ForEach(tv.castHistory, id: \.self) { entry in
                                    let item = CastHistoryCodec.decode(entry)
                                    HStack(spacing: 10) {
                                        Button {
                                            castLink = item.url
                                            if tv.require() { tv.castVideo(url: item.url, title: item.title.isEmpty ? "视频" : item.title) }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 2) {
                                                if !item.title.isEmpty {
                                                    Text(item.title).font(.system(size: 14, weight: .medium))
                                                        .foregroundStyle(.primary).lineLimit(1)
                                                }
                                                Text(item.url).font(.system(size: 12))
                                                    .foregroundStyle(.secondary).lineLimit(1)
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        Button { tv.deleteCastHistory(entry) } label: {
                                            Image(systemName: "trash").foregroundStyle(.red)
                                                .frame(width: 36, height: 36)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.vertical, 8)
                                    if entry != tv.castHistory.last { Divider() }
                                }
                                Button("清空历史") { tv.clearCastHistory() }
                                    .font(.system(size: 14)).foregroundStyle(.red)
                                    .frame(maxWidth: .infinity).frame(height: 42)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                        }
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
                                controlBtn("stop.fill", "停止") { tv.stopCast() }
                            }
                        }
                        .padding(18)
                    }
                    statusLine
                }
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 28)
            }
        }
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
    @State private var topPage = 0     // 顶部功能分页
    @State private var confirmPower = false
    @State private var confirmClean = false
    @State private var keyboardText = ""
    @State private var voiceText = ""
    @State private var showNumbers = false
    @State private var volExpanded = false
    @State private var volValue: Double = 20
    @State private var volDragging = false
    @State private var volHideTimer: Timer?
    @State private var volLastSent = Date.distantPast
    @State private var pickLabel: String?          // 手动选应用作为某快捷按钮
    @State private var kbScrollTick = 0

    private var remotePage: some View {
        ZStack {
            PresetBackground()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 16) {
                        pageHeader("遥控器")
                        modeSegment
                        topFunctions
                        if remoteMode == 0 {
                            dpad
                        } else {
                            touchArea(height: 330)
                        }
                        keyGroup
                        if showNumbers { numberPad }
                        keyboardCard.id("kbCard")
                        statusLine
                    }
                    // 底部留足原生底栏高+安全区+余量，键盘卡/状态行不被底栏压住
                    .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 110)
                    // 点空白收起音量条：只接没被按钮/音量条吃掉的点按，
                    // 不再铺全屏透明层（v1.3 那层把展开的点按也吞了，条刚出就被收回）
                    .background(Color.clear.contentShape(Rectangle())
                        .onTapGesture { if volExpanded { collapseVolume() } })
                }
                .onChange(of: kbScrollTick) { _, _ in
                    withAnimation { proxy.scrollTo("kbCard", anchor: .bottom) }
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: volExpanded)
        .sheet(item: Binding(get: { pickLabel.map { PickLabel(name: $0) } },
                             set: { pickLabel = $0?.name })) { item in
            ShortcutPickSheet(label: item.name)
        }
        .onChange(of: tv.shortcutPickLabel) { _, v in
            if let v { pickLabel = v; tv.shortcutPickLabel = nil }
        }
        .onAppear { if tv.connected { tv.sendRaw("136>>"); tv.sendRaw("140>>") } }
        .onChange(of: tv.volume) { _, v in
            if !volDragging { volValue = v }
        }
    }

    // 胶囊分段：高48，内两等分
    private var modeSegment: some View {
        HStack(spacing: 0) {
            segmentBtn(0, "按键遥控")
            segmentBtn(1, "触屏遥控")
        }
        .padding(4)
        .glass(in: Capsule(style: .continuous), scheme: scheme)
    }
    private func segmentBtn(_ idx: Int, _ title: String) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { remoteMode = idx } } label: {
            Text(title).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(remoteMode == idx ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(remoteMode == idx ? NT.chipBG(scheme) : Color.clear,
                            in: Capsule(style: .continuous))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // 顶部功能左右滑动分页：两页各五等分 + 圆点指示
    private var topFunctions: some View {
        VStack(spacing: 8) {
            TabView(selection: $topPage) {
                HStack(spacing: 0) {
                    topConfirmBtn("power", "电源", .red, isPresented: $confirmPower,
                                  title: "确认按电源键？电视会待机/唤醒", confirmLabel: "电源") { tv.key(20) }
                    topBtn("camera.viewfinder", "屏幕截图", .blue) { if tv.require() { tv.send("225>>") } }
                    topBtn("clock.arrow.circlepath", "历史记录", .purple) { if tv.require() { tv.send("246>>") } }
                    topBtn("keyboard", "键盘输入", .teal) { kbScrollTick += 1 }
                    topConfirmBtn("trash", "深度清理", .orange, isPresented: $confirmClean,
                                  title: "确认深度清理电视？", confirmLabel: "清理") { tv.send("247>>1") }
                }
                .tag(0)
                HStack(spacing: 0) {
                    topBtn("arrow.right.to.line", "信源", .blue) { tv.key(29) }
                    shortcutBtn("wifi", "网络", .teal,
                                keywords: ["网络设置", "网络", "无线", "以太网", "连接", "WiFi", "WIFI"],
                                packageKeywords: ["network", "wifi", "wlan"],
                                candidates: ["com.tcl.networksettings", "com.tcl.wifi", "com.tcl.network"])
                    shortcutBtn("person.crop.circle", "用户中心", .purple,
                                keywords: ["用户中心", "个人中心", "我的"],
                                packageKeywords: ["usercenter", "user"],
                                candidates: ["com.tcl.usercenter"])
                    shortcutBtn("gearshape", "设置", .orange,
                                keywords: ["设置"],
                                packageKeywords: ["settings", "setting"],
                                candidates: ["com.tcl.settings", "com.android.tv.settings",
                                                     "com.tcl.tv.settings", "com.android.settings"])
                    shortcutBtn("externaldrive", "U盘", .green,
                                keywords: ["U盘", "文件管理", "文件", "媒体中心", "媒体"],
                                packageKeywords: ["filemanager", "fileexplorer", "mediacenter", "documentsui", "usb"],
                                candidates: ["com.tcl.mediacenter", "com.tcl.fileexplorer",
                                                     "com.android.documentsui", "com.tcl.filemanager"])
                }
                .tag(1)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 86)
            HStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { i in
                    Capsule()
                        .fill(topPage == i ? Color.primary.opacity(0.85) : Color.secondary.opacity(0.4))
                        .frame(width: topPage == i ? 16 : 6, height: 6)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: topPage)
        }
    }
    private func topBtnLabel(_ icon: String, _ title: String, _ color: Color) -> some View {
        VStack(spacing: 7) {
            ZStack {
                Image(systemName: icon).foregroundStyle(color).font(.system(size: 21, weight: .medium))
            }
            .frame(width: 56, height: 56)
            .glass(in: Circle(), scheme: scheme)
            Text(title).font(.system(size: 12)).foregroundStyle(.primary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
    private func topBtn(_ icon: String, _ title: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { topBtnLabel(icon, title, color) }
            .buttonStyle(.plain)
    }
    /// 第二页快捷按钮：点按自动匹配/开记住的；长按重新选择应用或清除记忆
    private func shortcutBtn(_ icon: String, _ title: String, _ color: Color,
                             keywords: [String], packageKeywords: [String],
                             candidates: [String]) -> some View {
        Button {
            tv.openShortcut(label: title, keywords: keywords,
                            packageKeywords: packageKeywords, candidates: candidates)
        } label: { topBtnLabel(icon, title, color) }
        .buttonStyle(.plain)
        .contextMenu {
            Button { pickLabel = title } label: {
                Label("重新选择应用", systemImage: "list.bullet")
            }
            if tv.rememberedShortcut(title) != nil {
                Button(role: .destructive) { tv.clearShortcut(title) } label: {
                    Label("清除记忆（\(tv.rememberedShortcut(title) ?? "")）", systemImage: "trash")
                }
            }
        }
    }
    /// 二次确认从按钮处展开：锚定按钮的 popover，箭头指向按钮，不再跑屏幕底部
    private func topConfirmBtn(_ icon: String, _ title: String, _ color: Color,
                               isPresented: Binding<Bool>, title confirmTitle: String,
                               confirmLabel: String, action: @escaping () -> Void) -> some View {
        Button { if tv.require() { isPresented.wrappedValue = true } } label: {
            topBtnLabel(icon, title, color)
        }
        .buttonStyle(.plain)
        .popover(isPresented: isPresented, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
            VStack(spacing: 14) {
                Text(confirmTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("取消") { isPresented.wrappedValue = false }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(NT.chipBG(scheme), in: Capsule(style: .continuous))
                    Button(confirmLabel) {
                        isPresented.wrappedValue = false
                        action()
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(Color.red, in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(18)
            .frame(width: 270)
            .presentationCompactAdaptation(.popover)
        }
    }

    // 方向圆盘：直径330居中，OK 125同心(38%)，箭头距圆心114
    private var dpad: some View {
        GeometryReader { geo in
            let d = min(geo.size.width - 70, 330)
            let ok = d * 0.38
            let r = (d / 2 + ok / 2) / 2
            ZStack {
                Color.clear
                    .frame(width: d, height: d)
                    .glass(in: Circle(), scheme: scheme)
                Circle().strokeBorder(NT.strokeGradient(scheme), lineWidth: 1)
                    .frame(width: ok + 18, height: ok + 18)
                dpadArrow("chevron.up", 11).offset(y: -r)
                dpadArrow("chevron.down", 12).offset(y: r)
                dpadArrow("chevron.left", 13).offset(x: -r)
                dpadArrow("chevron.right", 14).offset(x: r)
                Button { tv.key(15) } label: {
                    Text("OK").font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: ok, height: ok)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glass(in: Circle(), scheme: scheme)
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

    // 按键组：左3列圆钮(72*3+16*2=248) + 间隔16 + 右音量胶囊64 = 328，内容宽400内左右各36居中
    private var keyGroup: some View {
        HStack(spacing: 16) {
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
            volumeCapsule
        }
        .frame(width: 328)   // 248+16+64 固定几何，整组居中
        // 展开条挂在按键组 overlay：右缘对齐胶囊右缘、底边对齐胶囊底边向上生长，
        // 固定偏移不依赖 preference 坐标，滚动时随按键组走
        .overlay(alignment: .bottomTrailing) {
            if volExpanded {
                verticalVolumeBar
                    .transition(.scale(scale: 0.55, anchor: .bottom).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .frame(maxWidth: .infinity)
    }
    private func circleBtn(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 21, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 72, height: 72)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(in: Circle(), scheme: scheme)
    }

    // 音量胶囊（右侧）：上下端步进+/−长按连发，中间点按展开竖向音量条
    private var volumeCapsule: some View {
        VStack(spacing: 0) {
            RepeatButton(interval: 0.2) { tv.key(21) } label: {
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 19))
                    .frame(width: 64, height: 56)
            }
            Button { volExpanded ? collapseVolume() : expandVolume() } label: {
                VStack(spacing: 2) {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 15))
                    Text("\(Int(tv.volume))").font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                .foregroundStyle(.secondary)
                .frame(width: 64, height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            RepeatButton(interval: 0.2) { tv.key(22) } label: {
                Image(systemName: "speaker.wave.1.fill").font(.system(size: 19))
                    .frame(width: 64, height: 56)
            }
        }
        .foregroundStyle(.primary)
        .frame(width: 64, height: 160)
        .glass(in: Capsule(style: .continuous), scheme: scheme)
    }

    // 竖向音量条：高280宽76，底边对齐音量胶囊底边向上展开，填充高度=音量，上下滑动调音
    private var verticalVolumeBar: some View {
        let barH: CGFloat = 280
        return ZStack(alignment: .bottom) {
            Capsule(style: .continuous)
                .fill(LinearGradient(colors: [NT.spark, .blue],
                                     startPoint: .bottom, endPoint: .top))
                .frame(width: 76, height: max(70, barH * CGFloat(min(max(volValue, 0), 100)) / 100))
            VStack(spacing: 0) {
                Image(systemName: volValue <= 0 ? "speaker.slash.fill" : "speaker.wave.3.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .padding(.top, 22)
                Spacer()
                Text("\(Int(volValue))")
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                    .padding(.bottom, 20)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
        }
        .frame(width: 76, height: barH)
        .clipShape(Capsule(style: .continuous))
        .glass(in: Capsule(style: .continuous), scheme: scheme)
        .contentShape(Capsule(style: .continuous))
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                if !volDragging {
                    volDragging = true
                    volHideTimer?.invalidate()
                }
                let frac = min(max(1 - g.location.y / barH, 0), 1)
                volValue = Double(frac * 100)
                let now = Date()
                if now.timeIntervalSince(volLastSent) > 0.15 {
                    volLastSent = now
                    tv.sendRaw("130>>\(Int(volValue))")
                }
            }
            .onEnded { _ in
                volDragging = false
                tv.send("130>>\(Int(volValue))")
                scheduleVolumeHide()
            })
    }
    private func expandVolume() {
        guard tv.require() else { return }
        volValue = tv.volume
        tv.sendRaw("136>>")
        withAnimation { volExpanded = true }
        scheduleVolumeHide()
    }
    private func scheduleVolumeHide() {
        volHideTimer?.invalidate()
        volHideTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { _ in
            Task { @MainActor in collapseVolume() }
        }
    }
    private func collapseVolume() {
        volHideTimer?.invalidate(); volHideTimer = nil
        withAnimation { volExpanded = false }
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
        let nums = tv.storageText.split(whereSeparator: { !$0.isNumber && $0 != "." })
            .compactMap { Double($0) }
        guard nums.count >= 2 else { return tv.storageText }
        func gb(_ mb: Double) -> String {
            mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
        }
        return "总 \(gb(nums[0])) · 可用 \(gb(nums[1]))"
    }

    private var myPage: some View {
        ZStack {
            PresetBackground()
            ScrollView {
                VStack(spacing: 14) {
                    pageHeader("我的")
                    deviceCard
                    SectionLabel(text: "背景")
                    backgroundPicker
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
                        if showDiag {
                            Button {
                                UIPasteboard.general.string = tv.diag.joined(separator: "\n")
                                tv.setStatus("诊断日志已复制")
                            } label: {
                                Label("复制日志", systemImage: "doc.on.doc")
                                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                                    .frame(maxWidth: .infinity).frame(height: 46)
                                    .background(Color.blue, in: Capsule(style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 18).padding(.bottom, 18)
                        }
                    }
                    Text("小智多屏 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")（\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")）· 无广告 · 只连局域网电视")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 28)
            }
        }
    }

    // 背景预设选择：横向预览卡，点选立即全 App 生效并保存
    private var backgroundPicker: some View {
        NoctraCard {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(BgPreset.allCases) { p in
                        Button {
                            withAnimation(.easeInOut(duration: 0.25)) { presetRaw = p.rawValue }
                        } label: {
                            VStack(spacing: 8) {
                                ZStack(alignment: .topTrailing) {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .fill(p.preview)
                                        .frame(width: 68, height: 92)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                .strokeBorder(presetRaw == p.rawValue ? NT.spark : Color.white.opacity(0.18),
                                                              lineWidth: presetRaw == p.rawValue ? 2.5 : 1))
                                    if presetRaw == p.rawValue {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 18))
                                            .foregroundStyle(NT.spark)
                                            .padding(6)
                                    }
                                }
                                Text(p.title)
                                    .font(.system(size: 12, weight: presetRaw == p.rawValue ? .semibold : .regular))
                                    .foregroundStyle(.primary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
        }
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
            ZStack {
                PresetBackground()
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
                            .listRowBackground(NT.chipBG(scheme))
                        }
                    }
                    Section("局域网搜索") {
                        Button(tv.scanning ? "扫描中…（约5秒）" : "开始搜索") { tv.scan() }
                            .disabled(tv.scanning)
                            .listRowBackground(NT.chipBG(scheme))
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
                            .listRowBackground(NT.chipBG(scheme))
                        }
                    }
                    Section("手动填 IP") {
                        HStack {
                            TextField("192.168.1.20", text: $manualIP)
                                .keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
                            Button("连接") { tv.connect(ip: manualIP); dismiss() }
                        }
                        .listRowBackground(NT.chipBG(scheme))
                        Text("电视 IP 在电视 设置 → 网络 里看。手机和电视要连同一 WiFi。")
                            .font(.footnote).foregroundStyle(.secondary)
                            .listRowBackground(NT.chipBG(scheme))
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
            .onAppear { if !tv.connected, !tv.scanning { tv.scan() } }
            .onDisappear { tv.stopScan() }
        }
        .presetScheme()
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
            ZStack {
                PresetBackground()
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
            }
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
        .presetScheme()
    }
}

struct PickLabel: Identifiable { let name: String; var id: String { name } }

// MARK: - 手动选应用作为快捷按钮（自动匹配失败兜底，选完记住）
struct ShortcutPickSheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var scheme
    let label: String
    @State private var search = ""
    var filtered: [TVApp] {
        search.isEmpty ? tv.apps
            : tv.apps.filter { $0.name.localizedCaseInsensitiveContains(search)
                               || $0.package.localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        NavigationStack {
            ZStack {
                PresetBackground()
                List {
                    Section {
                        SheetHeader(title: "选应用")
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        Text("选一个应用作为「\(label)」打开，选完记住，以后点「\(label)」直接开它。长按「\(label)」按钮可重新选择。")
                            .font(.footnote).foregroundStyle(.secondary)
                            .listRowBackground(NT.chipBG(scheme))
                    }
                    Section {
                        if tv.appsLoading {
                            HStack { ProgressView(); Text("加载应用列表…") }
                                .listRowBackground(NT.chipBG(scheme))
                        } else if tv.apps.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("应用列表是空的，电视没回列表。确认已连上电视后点下面重新拉。")
                                    .foregroundStyle(.secondary)
                                Button("重新拉应用列表") { tv.loadApps() }
                                    .buttonStyle(.bordered)
                            }
                            .listRowBackground(NT.chipBG(scheme))
                        }
                        ForEach(filtered) { app in
                            Button {
                                tv.pickShortcut(label: label, app: app)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    AsyncImage(url: URL(string: app.iconURL)) { phase in
                                        if let img = phase.image { img.resizable().scaledToFit() }
                                        else { Image(systemName: "app.fill").foregroundStyle(.secondary) }
                                    }
                                    .frame(width: 42, height: 42)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.name).foregroundStyle(.primary)
                                        Text(app.package)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary).lineLimit(1)
                                        if app.isSystem {
                                            Text("系统").font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if tv.rememberedShortcut(label) == app.package {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(NT.spark)
                                    }
                                }
                            }
                            .listRowBackground(NT.chipBG(scheme))
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .searchable(text: $search, prompt: "搜应用名或包名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { tv.loadApps() } label: { Image(systemName: "arrow.clockwise") }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
            .onAppear { if tv.apps.isEmpty && tv.connected { tv.loadApps() } }
        }
        .presetScheme()
    }
}

// MARK: - 应用管理（包名小字显示，方便核对遥控器第二页包名）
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
            ZStack {
                PresetBackground()
                List {
                    Section {
                        SheetHeader(title: "电视应用")
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    }
                    if !tv.storageText.isEmpty {
                        Section {
                            Text("存储：\(storageDisplay)").font(.footnote).foregroundStyle(.secondary)
                                .listRowBackground(NT.chipBG(scheme))
                        }
                    }
                    Section {
                        if tv.appsLoading {
                            HStack { ProgressView(); Text("加载应用列表…") }
                                .listRowBackground(NT.chipBG(scheme))
                        } else if tv.apps.isEmpty {
                            Text("暂无应用，点右上角刷新").foregroundStyle(.secondary)
                                .listRowBackground(NT.chipBG(scheme))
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
                                    Text(app.package)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary).lineLimit(1)
                                    if !app.versionName.isEmpty || app.isSystem {
                                        Text("\(app.versionName)\(app.isSystem ? " · 系统" : "")")
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button("启动") { tv.openApp(package: app.package, label: app.name) }
                                    .buttonStyle(.bordered).font(.footnote)
                                Button(role: .destructive) { uninstallTarget = app } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                // 二次确认锚定这一行的垃圾桶按钮展开，箭头指向该行，不再飘列表顶部
                                .popover(isPresented: Binding(
                                            get: { uninstallTarget?.package == app.package },
                                            set: { if !$0 { uninstallTarget = nil } }),
                                         attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                                    VStack(spacing: 14) {
                                        Text("卸载「\(app.name)」？")
                                            .font(.system(size: 15, weight: .semibold))
                                            .multilineTextAlignment(.center)
                                        HStack(spacing: 12) {
                                            Button("取消") { uninstallTarget = nil }
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(.primary)
                                                .frame(maxWidth: .infinity).frame(height: 44)
                                                .background(NT.chipBG(scheme), in: Capsule(style: .continuous))
                                            Button("卸载") {
                                                tv.send("223>>UNINSTALL>>\(app.package)>>\(app.name)")
                                                uninstallTarget = nil
                                            }
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity).frame(height: 44)
                                            .background(Color.red, in: Capsule(style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(18)
                                    .frame(width: 270)
                                    .presentationCompactAdaptation(.popover)
                                }
                            }
                            .listRowBackground(NT.chipBG(scheme))
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .searchable(text: $search, prompt: "搜应用")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { tv.loadApps(); tv.send("239>>1") } label: { Image(systemName: "arrow.clockwise") }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
            .onAppear { if tv.apps.isEmpty { tv.loadApps() }; tv.send("239>>1") }
        }
        .presetScheme()
    }
}

// MARK: - 应用推送（选 APK 自动解析包名/版本，大按钮，实时状态）
struct InstallSheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var scheme
    @State private var showImporter = false
    @State private var apkURL: URL?
    @State private var parseNote = ""
    @State private var parseOK = false
    @State private var versionName = ""
    @State private var localMsg = ""
    @AppStorage("pushPackage") private var package = ""
    @AppStorage("pushName") private var name = ""
    @AppStorage("pushVersionCode") private var versionCode = ""

    private var missing: [String] {
        var m: [String] = []
        if apkURL == nil { m.append("APK 文件") }
        if package.trimmingCharacters(in: .whitespaces).isEmpty { m.append("包名") }
        if name.trimmingCharacters(in: .whitespaces).isEmpty { m.append("应用名") }
        if Int(versionCode.trimmingCharacters(in: .whitespaces)) == nil { m.append("versionCode（数字）") }
        return m
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PresetBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        SheetHeader(title: "应用推送")
                        SectionLabel(text: "APK 文件")
                        Button { showImporter = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "doc.zipper")
                                    .font(.system(size: 22)).foregroundStyle(.blue)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(apkURL?.lastPathComponent ?? "选择 APK")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2).multilineTextAlignment(.leading)
                                    Text(apkURL == nil ? "选完自动识别包名和版本" : "点按重新选择")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                            }
                            .padding(18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), scheme: scheme)
                        if !parseNote.isEmpty {
                            Text(parseNote)
                                .font(.footnote)
                                .foregroundStyle(parseOK ? Color.secondary : Color.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        SectionLabel(text: "应用信息（自动识别，可手改）")
                        NoctraCard {
                            VStack(spacing: 0) {
                                fieldRow("包名", "如 com.example.app", $package, mono: true)
                                Divider()
                                fieldRow("应用名", "应用名", $name, mono: false)
                                Divider()
                                fieldRow("versionCode", "数字", $versionCode, mono: true, number: true)
                                if !versionName.isEmpty {
                                    Divider()
                                    HStack(spacing: 16) {
                                        Text("版本").foregroundStyle(.secondary)
                                        Spacer()
                                        Text(versionName)
                                    }
                                    .font(.system(size: 15))
                                    .frame(height: 50)
                                }
                            }
                            .padding(.horizontal, 18).padding(.vertical, 4)
                        }
                        Button { push() } label: {
                            Label("推送到电视安装", systemImage: "tray.and.arrow.up.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 60)
                                .background(missing.isEmpty ? Color.blue : Color.gray.opacity(0.55),
                                            in: Capsule(style: .continuous))
                                .contentShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        if !missing.isEmpty {
                            Text("还差：\(missing.joined(separator: "、"))")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !localMsg.isEmpty {
                            Text(localMsg).font(.footnote).foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !tv.installStatus.isEmpty {
                            NoctraCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(tv.installStatus)
                                        .font(.system(size: 15, weight: .semibold))
                                    if !tv.installReply.isEmpty {
                                        Text("电视回复：\(tv.installReply)")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                    Text("电视屏幕弹「同意」后点同意；没反应看「我的」诊断日志里有没有 HTTP 请求（电视来下载 APK 的记录）。")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(18)
                            }
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 28)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [UTType(filenameExtension: "apk") ?? .data]) { result in
                switch result {
                case .success(let url):
                    apkURL = url
                    localMsg = ""
                    parseAPK(url)
                case .failure(let e):
                    localMsg = "选 APK 失败：\(e.localizedDescription)"
                }
            }
        }
        .presetScheme()
    }

    private func fieldRow(_ label: String, _ hint: String, _ text: Binding<String>,
                          mono: Bool, number: Bool = false) -> some View {
        HStack(spacing: 16) {
            Text(label).foregroundStyle(.secondary)
                .frame(width: 104, alignment: .leading)
            TextField(hint, text: text)
                .font(mono ? .system(size: 14, design: .monospaced) : .system(size: 15))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .keyboardType(number ? .numberPad : .default)
        }
        .frame(height: 50)
    }

    private func parseAPK(_ url: URL) {
        parseNote = "识别中…"
        parseOK = false
        DispatchQueue.global(qos: .userInitiated).async {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let info = try APKParser.parse(file: url)
                DispatchQueue.main.async {
                    if let p = info.package { package = p }
                    if let vc = info.versionCode { versionCode = String(vc) }
                    versionName = info.versionName ?? ""
                    if let label = info.label, !label.isEmpty {
                        name = label
                    } else if name.isEmpty {
                        name = url.deletingPathExtension().lastPathComponent
                    }
                    parseOK = true
                    var bits: [String] = []
                    if let p = info.package { bits.append("包名 \(p)") }
                    if let vc = info.versionCode { bits.append("versionCode \(vc)") }
                    if let vn = info.versionName { bits.append("版本 \(vn)") }
                    if info.label == nil { bits.append("应用名没读到（资源引用），已用文件名，可手改") }
                    parseNote = "已自动识别：" + bits.joined(separator: " · ")
                    tv.log("APK 解析成功 \(bits.joined(separator: " "))")
                }
            } catch {
                DispatchQueue.main.async {
                    parseOK = false
                    parseNote = "自动识别失败：\(error.localizedDescription)。包名/应用名/versionCode 请手填。"
                    if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
                    tv.log("APK 解析失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func push() {
        guard missing.isEmpty, let apkURL else {
            localMsg = "还差：\(missing.joined(separator: "、"))，补齐再推"
            return
        }
        guard tv.require() else {
            localMsg = "还没连接电视，先连接再推"
            return
        }
        localMsg = ""
        tv.pushAPK(file: apkURL,
                   package: package.trimmingCharacters(in: .whitespaces),
                   name: name.trimmingCharacters(in: .whitespaces),
                   versionCode: versionCode.trimmingCharacters(in: .whitespaces))
    }
}

// MARK: - 远程控制 / 历史 / 链接
struct TouchpadSheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var scheme
    var body: some View {
        NavigationStack {
            ZStack {
                PresetBackground()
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
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        }
        .presetScheme()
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
            ZStack {
                PresetBackground()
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
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 28)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        }
        .presetScheme()
    }
}

struct LinkCastSheet: View {
    @EnvironmentObject var tv: TVModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var scheme
    @State private var link = ""
    @State private var msg = ""
    @StateObject private var helper = LinkCastHelper()
    var body: some View {
        NavigationStack {
            ZStack {
                PresetBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        SheetHeader(title: "链接投屏")
                        SectionLabel(text: "直链 / 抖音·快手·B站分享链接")
                        NoctraCard {
                            VStack(spacing: 12) {
                                TextField("粘贴直链，或抖音/快手/B站分享文字整段", text: $link, axis: .vertical)
                                    .lineLimit(2...4)
                                    .padding(14)
                                    .background(NT.insetBG(scheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                Button {
                                    helper.cast(text: link) { r in
                                        tv.addCastHistory(title: r.title, url: r.url)
                                        tv.castVideo(url: r.url, title: r.title)
                                        dismiss()
                                    }
                                } label: {
                                    Label("投到电视", systemImage: "play.tv.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity).frame(height: 52)
                                        .background(Color.blue, in: Capsule(style: .continuous))
                                }
                                .buttonStyle(.plain)
                                LinkResolveStatusView(helper: helper) { original in
                                    tv.castVideo(url: original, title: URL(string: original)?.lastPathComponent ?? "视频")
                                    dismiss()
                                }
                                if !msg.isEmpty {
                                    Text(msg).font(.footnote).foregroundStyle(.orange)
                                }
                            }
                            .padding(18)
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 28)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        }
        .presetScheme()
    }
}
