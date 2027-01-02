import SwiftUI
import UniformTypeIdentifiers
import UIKit
import ReplayKit

// MARK: - 电视 / 车机模式切换（同一 IPA，记住上次模式）
struct ModeSwitchBar: View {
    @EnvironmentObject var tv: TVModel
    @EnvironmentObject var car: CarModel
    @Environment(\.colorScheme) var scheme
    @AppStorage("deviceMode") private var mode = "tv"

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                modeBtn("tv", "电视", "tv.fill")
                modeBtn("car", "车机", "car.fill")
            }
            .padding(4)
            .glass(in: Capsule(style: .continuous), scheme: scheme)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Circle()
                    .fill(mode == "car"
                          ? (car.connected ? Color.green : Color.orange)
                          : (tv.connected ? Color.green : Color.gray))
                    .frame(width: 8, height: 8)
                Text(mode == "car" ? car.state.label
                     : (tv.connected ? "电视已连接" : "电视未连接"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }
    private func modeBtn(_ value: String, _ title: String, _ icon: String) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { mode = value }
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(mode == value ? Color.primary : Color.secondary)
                .frame(width: 82, height: 36)
                .background(mode == value ? NT.chipBG(scheme) : Color.clear,
                            in: Capsule(style: .continuous))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 车机模式根界面（原生 TabView 液态玻璃底栏）
struct CarRootView: View {
    @EnvironmentObject var car: CarModel
    @State private var tab = 0
    @State private var showScreenshot = false
    @State private var showInstall = false
    @State private var showADB = false

    var body: some View {
        TabView(selection: $tab) {
            CarHomePage(tab: $tab, showInstall: $showInstall, showADB: $showADB)
                .tabItem { Label("首页", systemImage: "house.fill") }.tag(0)
            CarCastPage()
                .tabItem { Label("投屏", systemImage: "play.rectangle.fill") }.tag(1)
            CarRemotePage()
                .tabItem { Label("遥控器", systemImage: "dot.radiowaves.left.and.right") }.tag(2)
            CarAppsPage()
                .tabItem { Label("应用", systemImage: "square.grid.2x2.fill") }.tag(3)
            CarMyPage(showADB: $showADB)
                .tabItem { Label("我的", systemImage: "person.crop.circle.fill") }.tag(4)
        }
        .tint(NT.spark)
        .sheet(isPresented: $showScreenshot) { CarScreenshotSheet() }
        .sheet(isPresented: $showInstall) { CarInstallSheet() }
        .sheet(isPresented: $showADB) { CarADBCommandSheet() }
        .onChange(of: car.screenshotTick) { _, _ in showScreenshot = true }
    }
}

// MARK: - 车机通用头：只放标题。短状态在顶部模式栏、原因在状态卡，避免同一状态重复三处
struct CarHeader: View {
    let title: String
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ArtTitle(text: title)
            Spacer(minLength: 0)
        }
        .frame(height: 56)
    }
}

struct CarStatusLine: View {
    @EnvironmentObject var car: CarModel
    var body: some View {
        Group {
            // 失败原因已在状态卡里完整显示，状态行不再重复一遍占屏
            if !car.status.isEmpty, !isFailureState {
                Text(car.status).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private var isFailureState: Bool {
        switch car.state {
        case .failed, .portClosed, .timeout, .authRejected, .invalidAddress:
            return true
        default:
            return false
        }
    }
}

/// 连接状态说明卡：四种状态分开讲清，不静默
struct CarStateCard: View {
    @EnvironmentObject var car: CarModel
    var body: some View {
        NoctraCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(color)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 16, weight: .semibold))
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
        }
    }
    private var icon: String {
        switch car.state {
        case .connected: return "checkmark.circle.fill"
        case .waitingAuth: return "hand.raised.fill"
        case .invalidAddress: return "textformat.abc"
        case .portClosed: return "wifi.exclamationmark"
        case .timeout: return "clock.badge.exclamationmark"
        case .authRejected: return "xmark.octagon.fill"
        case .connecting: return "arrow.triangle.2.circlepath"
        case .failed: return "exclamationmark.triangle.fill"
        case .disconnected: return "car.fill"
        }
    }
    private var color: Color {
        switch car.state {
        case .connected: return .green
        case .waitingAuth, .connecting, .invalidAddress, .timeout: return .orange
        case .portClosed, .authRejected, .failed: return .red
        case .disconnected: return .gray
        }
    }
    private var title: String {
        switch car.state {
        case .connected: return car.model.isEmpty ? "车机已连接" : car.model
        case .waitingAuth: return "等待车机授权"
        case .invalidAddress: return "车机地址格式不对"
        case .portClosed: return "连接被拒：5555 没人监听"
        case .timeout: return "连接超时：5555 无响应"
        case .authRejected: return "授权被拒"
        case .connecting: return "正在连接车机…"
        case .failed: return "连接失败"
        case .disconnected: return "未连接车机"
        }
    }
    private var detail: String {
        switch car.state {
        case .connected:
            return "\(car.carIP):5555 · Android \(car.androidVersion) · \(car.resolution)"
        case .waitingAuth:
            return "请看车机屏幕，授权弹窗出现时点「允许」。这一步只在首次连接时需要。"
        case .invalidAddress:
            return "填车机连 WiFi 后分到的 IPv4 地址，如 192.168.1.30（带 :5555 也行，会自动去掉）。手机 IP \(car.phoneIP.isEmpty ? "未知" : car.phoneIP)\(car.phoneSubnet.isEmpty ? "" : "，网段 \(car.phoneSubnet)")，车机地址应在同一网段，或先扫描。"
        case .portClosed:
            return "地址能到达，但车机 5555 没对外监听或连接被拒。详情在「我的 → 诊断日志」。"
        case .timeout:
            return "连接已强制走 WiFi 接口。确认 iPhone 已连车机热点、WiFi 图标在，再点领克固定地址 198.18.34.15 连接（别的地址找不到车机）。手机 IP \(car.phoneIP.isEmpty ? "未知" : car.phoneIP)\(car.phoneSubnet.isEmpty ? "" : "，网段 \(car.phoneSubnet)")。"
        case .authRejected:
            return "车机没接受这台 iPhone 的授权。重新连接，弹窗出现时在车机屏幕点允许。"
        case .connecting:
            return "正在和车机 \(car.carIP):5555 握手…"
        case .failed(let msg):
            return msg
        case .disconnected:
            return "手机连车机热点后点领克固定地址连接，或扫描/填 IP 连接。首次连接要在车机屏幕点允许授权。"
        }
    }
}

/// 连接卡：手动 IP + 扫描 + 结果
struct CarConnectCard: View {
    @EnvironmentObject var car: CarModel
    @Environment(\.colorScheme) var scheme
    @State private var manualIP = ""
    var body: some View {
        NoctraCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    TextField("车机 IP，如 198.18.34.15", text: $manualIP)
                        .padding(.horizontal, 14).frame(height: 48)
                        .background(NT.insetBG(scheme),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                    Button {
                        if let normalized = car.connect(ip: manualIP) {
                            manualIP = normalized
                        }
                    } label: {
                        Text("连接").font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 68, height: 48)
                            .background(Color.blue, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Text(car.phoneIP.isEmpty
                     ? "手机 WiFi IP：未知（确认连着 WiFi 并允许本地网络）"
                     : "手机 IP \(car.phoneIP)\(car.phoneSubnet.isEmpty ? "" : " · 网段 \(car.phoneSubnet)")")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    manualIP = "198.18.34.15"
                    car.connect(ip: "198.18.34.15")
                } label: {
                    Label("领克车机 198.18.34.15（连车机热点时点这个）", systemImage: "car.fill")
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(.primary)
                        .padding(.horizontal, 18).frame(height: 46)
                        .background(NT.chipBG(scheme), in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                Text("手机连车机热点时，领克车机 ADB 是固定地址 198.18.34.15（可带 :5555，App 会自动剥离），优先试这个；连接已强制走 WiFi 接口、禁用蜂窝，会自动依次试三种 CNXN 握手策略，收到 AUTH 即锁定。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !car.connectWarning.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(car.connectWarning)
                            .font(.footnote).foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .background(NT.insetBG(scheme),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                HStack(spacing: 10) {
                    Button {
                        if !car.scanning { car.scan() }
                    } label: {
                        Label(car.scanning ? "扫描中…" : "扫描局域网 5555",
                              systemImage: "wifi")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(.primary)
                            .padding(.horizontal, 18).frame(height: 46)
                            .background(NT.chipBG(scheme), in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    if car.connected {
                        Button { car.disconnect() } label: {
                            Text("断开").font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.red)
                                .padding(.horizontal, 18).frame(height: 46)
                                .background(NT.chipBG(scheme), in: Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
                ForEach(car.found) { f in
                    Button {
                        manualIP = f.ip
                        car.connect(ip: f.ip)
                    } label: {
                        HStack {
                            Image(systemName: "car")
                            Text(f.ip)
                            Spacer()
                            Text("5555 开放").foregroundStyle(.secondary)
                        }
                        .foregroundStyle(.primary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
        }
        .onAppear {
            car.refreshPhoneIP()
            if manualIP.isEmpty {
                let saved = car.carIP.isEmpty ? car.lastIP : car.carIP
                manualIP = CarModel.normalizeIPv4(saved) ?? saved
            }
        }
    }
}

func carInfoRow(_ k: String, _ v: String) -> some View {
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

// MARK: - 车机首页
struct CarHomePage: View {
    @EnvironmentObject var car: CarModel
    @Environment(\.colorScheme) var scheme
    @Binding var tab: Int
    @Binding var showInstall: Bool
    @Binding var showADB: Bool
    @State private var confirmClean = false

    var body: some View {
        ZStack {
            PresetBackground()
            ScrollView {
                VStack(spacing: 14) {
                    CarHeader(title: "小智车控")
                    CarStateCard()
                    if !car.connected { CarConnectCard() }
                    CarStatusLine()
                    SectionLabel(text: "常用功能")
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                        GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        FeatureButton(icon: "camera.viewfinder", title: "车机截屏",
                                      colors: [.green, .teal]) { car.screenshot() }
                        FeatureButton(icon: "square.grid.2x2.fill", title: "应用管理",
                                      colors: [.teal, .green]) {
                            tab = 3
                            if car.apps.isEmpty { car.loadApps() }
                        }
                        FeatureButton(icon: "tray.and.arrow.up.fill", title: "安装 APK",
                                      colors: [.blue, .purple]) { showInstall = true }
                        FeatureButton(icon: "trash", title: "深度清理",
                                      colors: [.orange, .yellow]) {
                            withAnimation { confirmClean.toggle() }
                        }
                        FeatureButton(icon: "play.rectangle.fill", title: "视频投屏",
                                      colors: [.indigo, .blue]) { tab = 1 }
                        FeatureButton(icon: "iphone.radiowaves.left.and.right", title: "桥接镜像",
                                      colors: [.pink, .red]) { tab = 1 }
                        FeatureButton(icon: "terminal.fill", title: "ADB 命令",
                                      colors: [.gray, .black]) { showADB = true }
                        FeatureButton(icon: "car.side", title: "车机预览",
                                      colors: [.cyan, .blue]) { tab = 2 }
                        FeatureButton(icon: "moon.fill", title: "息屏",
                                      colors: [.indigo, .purple]) { car.key(223, "息屏") }
                        FeatureButton(icon: "sun.max.fill", title: "唤醒",
                                      colors: [.orange, .pink]) { car.key(224, "唤醒") }
                    }
                    Button { car.fixScreenRotation() } label: {
                        Label("屏幕转正（投屏后画面颠倒点这里）",
                              systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(Color.blue, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Button { car.restoreAutoRotation() } label: {
                        Label("恢复自动旋转",
                              systemImage: "arrow.uturn.backward.circle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity).frame(height: 40)
                            .background(NT.chipBG(scheme),
                                        in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Text("转正会锁住方向，竖屏应用可能不再自动转；需要时点「恢复自动旋转」。")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if confirmClean {
                        NoctraCard {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("确认深度清理车机？")
                                    .font(.system(size: 16, weight: .semibold))
                                Text("只请求释放应用缓存空间并结束后台进程，不删应用、不改车机设置。")
                                    .font(.footnote).foregroundStyle(.secondary)
                                HStack(spacing: 12) {
                                    Button("取消") { withAnimation { confirmClean = false } }
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity).frame(height: 46)
                                        .background(NT.chipBG(scheme),
                                                    in: Capsule(style: .continuous))
                                    Button("清理") {
                                        withAnimation { confirmClean = false }
                                        car.deepClean()
                                    }
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity).frame(height: 46)
                                    .background(Color.red, in: Capsule(style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(18)
                        }
                    }
                    SectionLabel(text: "车机信息")
                    NoctraCard {
                        VStack(spacing: 0) {
                            carInfoRow("型号", car.model)
                            Divider()
                            carInfoRow("Android", car.androidVersion.isEmpty ? ""
                                       : "\(car.androidVersion)（SDK \(car.sdkVersion)）")
                            Divider()
                            carInfoRow("分辨率", car.resolution)
                            Divider()
                            carInfoRow("存储", car.storageText)
                            Divider()
                            carInfoRow("IP", car.carIP)
                        }
                        .padding(.horizontal, 18).padding(.vertical, 8)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 120)
            }
        }
    }
}


// MARK: - 车机投屏（桥接镜像 + 视频链接为主入口，旧接收端只做底部说明）
struct CarCastPage: View {
    @EnvironmentObject var car: CarModel
    @Environment(\.colorScheme) var scheme
    @State private var link = ""
    @StateObject private var linkHelper = LinkCastHelper()
    @State private var mode: CarLinkMode = .bridge
    @AppStorage("bridgeQuality") private var bridgeQuality = 1
    @State private var showBridgeLog = false
    @State private var bridgeLog = ""
    @State private var showLegacy = false
    @State private var groupAvailable = BridgeShared.isGroupAvailable

    var body: some View {
        ZStack {
            PresetBackground()
            ScrollView {
                VStack(spacing: 14) {
                    CarHeader(title: "车机投屏")
                    if !car.connected { CarStateCard() }
                    SectionLabel(text: "桥接镜像（整屏）")
                    bridgeCard
                    SectionLabel(text: "音乐投屏（AirPlay）")
                    NoctraCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("手机音乐 App 里的歌投到车机：封面、歌名、歌词上屏，声音走车机喇叭，方控可切歌。先更新桥接到 v11 并打开音乐接收，iPhone 与车机连同一 WiFi/车机热点，在音乐 App 点 AirPlay 选「小智桥接」。")
                                .font(.system(size: 15))
                                .fixedSize(horizontal: false, vertical: true)
                            Button { car.openMusicReceiver() } label: {
                                Label("打开车机音乐接收", systemImage: "music.note")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity).frame(height: 52)
                                    .background(Color.pink, in: Capsule(style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(!car.connected)
                        }
                        .padding(18)
                    }
                    SectionLabel(text: "视频链接投屏")
                    linkCard
                    SectionLabel(text: "播放控制")
                    playbackCard
                    if !car.castHistory.isEmpty {
                        SectionLabel(text: "投屏历史")
                        historyCard
                    }
                    SectionLabel(text: "旧镜像接收端（可选）")
                    legacyCard
                    CarStatusLine()
                }
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 120)
            }
        }
        .onAppear {
            groupAvailable = BridgeShared.isGroupAvailable
            refreshBridgeLog()
            if car.connected, car.bridgeInstalled == nil, !car.bridgeChecking {
                car.checkBridge()
            }
        }
    }

    // MARK: 桥接镜像卡
    private var bridgeCard: some View {
        NoctraCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("iPhone 整屏镜像到车机，走自研桥接（车机「小智桥接」收画面），不用 CarPlay。带应用声音（麦克风不采），声音走车机扬声器、音量跟车机媒体音量。镜像时手机和车机会同时出声：请把手机媒体音量调低/静音，只听车机（系统不允许替你静音手机扬声器）。")
                    .font(.system(size: 15))
                    .fixedSize(horizontal: false, vertical: true)
                bridgeStateRow
                if !car.bridgeStatus.isEmpty {
                    Text(car.bridgeStatus)
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if car.busy, !car.installStatus.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: car.installProgress).tint(NT.spark)
                        Text(car.installStatus).font(.system(size: 14))
                    }
                }
                resolutionPicker
                if !groupAvailable {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("共享配置未生效（自签可能剥离了 App Group）：广播扩展读不到这里的车机 IP 和分辨率，将用默认固定地址 \(BridgeShared.defaultCarIP):\(BridgeShared.bridgePort) + 高清 1080p。手机连车机热点时就是这个地址，可正常投；扩展日志也读不到，连接失败会以系统广播错误弹窗明说。")
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .background(NT.insetBG(scheme),
                                in: RoundedRectangle(cornerRadius: 16,
                                                     style: .continuous))
                }
                bridgeButtons
                broadcastPickerRow
                Text("步骤：① 连接车机 → ② 打开车机桥接（车机显示等待连接）→ ③ 点上方「开始广播」，在系统弹窗选「小智多屏」开始；或控制中心长按录屏按钮选「小智多屏」。停止：控制中心点录屏停止。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                bridgeLogSection
            }
            .padding(18)
        }
    }

    private var bridgeStateRow: some View {
        HStack(spacing: 10) {
            Image(systemName: bridgeStateIcon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(bridgeStateColor)
            Text(bridgeStateText)
                .font(.system(size: 15, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if car.bridgeChecking || car.bridgeBusy {
                ProgressView()
            }
        }
        .padding(12)
        .background(NT.insetBG(scheme),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private var bridgeStateIcon: String {
        if !car.connected { return "car.fill" }
        switch car.bridgeInstalled {
        case .some(true): return "checkmark.circle.fill"
        case .some(false): return "arrow.down.circle.fill"
        case .none: return "questionmark.circle.fill"
        }
    }
    private var bridgeStateColor: Color {
        if !car.connected { return .gray }
        switch car.bridgeInstalled {
        case .some(true): return .green
        case .some(false): return .orange
        case .none: return .secondary
        }
    }
    private var bridgeStateText: String {
        if !car.connected { return "先连接车机，连接后自动检测桥接装没装" }
        if car.bridgeChecking { return "正在检测车机桥接…" }
        switch car.bridgeInstalled {
        case .some(true):
            return "车机已装小智桥接（\(BridgeShared.bridgePackage)）"
        case .some(false):
            return car.bundledBridgeAPK != nil
                ? "车机还没装小智桥接，点「一键安装桥接」"
                : "车机还没装小智桥接，且桥接 APK 未内置到这个 IPA"
        case .none:
            return "还没检测桥接，点「检测桥接」"
        }
    }

    private var resolutionPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                resolutionBtn(0, "流畅 720p")
                resolutionBtn(1, "高清 1080p")
                resolutionBtn(2, "极致 1080p")
            }
            .padding(4)
            .glass(in: Capsule(style: .continuous), scheme: scheme)
            Text("流畅 4Mbps · 高清 8Mbps（默认）· 极致 15Mbps。极致档对车机热点带宽要求高，卡顿时会自动降档，恢复后再升回。")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    private func resolutionBtn(_ quality: Int, _ title: String) -> some View {
        Button {
            bridgeQuality = quality
            car.writeBridgeSharedConfig()
            groupAvailable = BridgeShared.isGroupAvailable
        } label: {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(bridgeQuality == quality
                                 ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background(bridgeQuality == quality ? NT.chipBG(scheme) : Color.clear,
                            in: Capsule(style: .continuous))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var bridgeButtons: some View {
        if car.bridgeInstalled == true {
            Button { car.launchBridge() } label: {
                Label("打开车机桥接并准备投屏",
                      systemImage: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(Color.blue, in: Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(car.bridgeBusy || !car.connected)
        } else if car.bundledBridgeAPK != nil {
            Button { car.installBridge() } label: {
                Label("一键安装桥接并打开",
                      systemImage: "tray.and.arrow.down.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(Color.blue, in: Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(car.bridgeBusy || car.busy || !car.connected)
        } else {
            // APK 未内置：明说 + 手动路径，不做假按钮
            VStack(alignment: .leading, spacing: 6) {
                Label("桥接 APK 未内置", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("这个 IPA 里没有桥接 APK（工程资源 XiaozhiTV/Resources/xiaozhi-bridge.apk），一键安装用不了。手动安装：回首页「安装 APK」选桥接 APK 文件装到车机，装好后回这里点「检测桥接」。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(NT.insetBG(scheme),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        HStack(spacing: 10) {
            Button { car.checkBridge() } label: {
                Text(car.bridgeChecking ? "检测中…" : "检测桥接")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(NT.chipBG(scheme),
                                in: Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(car.bridgeChecking || !car.connected)
            if car.bridgeInstalled == true, car.bundledBridgeAPK != nil {
                Button { car.installBridge() } label: {
                    Text("重装/更新桥接")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(NT.chipBG(scheme),
                                    in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(car.bridgeBusy || car.busy || !car.connected)
            }
        }
    }

    /// 系统广播选择器：点按弹出系统弹窗选「小智多屏」开始整屏广播。
    /// 扩展没被系统识别时弹窗里不会有「小智多屏」，文案明说改走控制中心确认。
    private var broadcastPickerRow: some View {
        ZStack {
            BroadcastPickerView()
                .frame(maxWidth: .infinity).frame(height: 52)
                .background(NT.chipBG(scheme),
                            in: Capsule(style: .continuous))
            Label("开始广播（选「小智多屏」）",
                  systemImage: "record.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .allowsHitTesting(false)
        }
    }

    private var bridgeLogSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup(isExpanded: $showBridgeLog) {
                VStack(alignment: .leading, spacing: 8) {
                    ScrollView {
                        Text(bridgeLog.isEmpty
                             ? (groupAvailable
                                ? "暂无扩展日志（开始广播后这里能看到连接/推流记录）"
                                : "共享配置未生效，扩展日志读不到；连接失败看系统广播错误弹窗")
                             : bridgeLog)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(height: 160)
                    HStack(spacing: 10) {
                        Button("刷新日志") { refreshBridgeLog() }
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity).frame(height: 40)
                            .background(NT.chipBG(scheme),
                                        in: Capsule(style: .continuous))
                        Button("清空日志") {
                            BridgeShared.clearLog()
                            refreshBridgeLog()
                        }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity).frame(height: 40)
                        .background(NT.chipBG(scheme),
                                    in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 8)
            } label: {
                Text("广播扩展日志")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            .onChange(of: showBridgeLog) { _, expanded in
                if expanded { refreshBridgeLog() }
            }
        }
    }
    private func refreshBridgeLog() {
        groupAvailable = BridgeShared.isGroupAvailable
        bridgeLog = BridgeShared.readLog() ?? ""
    }

    // MARK: 旧接收端（底部可选说明，不拉起）
    private var legacyCard: some View {
        NoctraCard {
            DisclosureGroup(isExpanded: $showLegacy) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("OsnPlay / DiPlay 等 CarPlay 接收端不再作为镜像入口，这里只检测车机装没装，不拉起、不自动安装。整屏镜像用上方桥接。")
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if car.mirrorChecking {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在检测…").font(.system(size: 14))
                        }
                    } else if car.mirrorChecked {
                        if car.mirrorReceivers.isEmpty {
                            Text("车机没装已知旧接收端。")
                                .font(.system(size: 14))
                        } else {
                            ForEach(car.mirrorReceivers) { r in
                                HStack {
                                    Text(r.name).font(.system(size: 14))
                                    Spacer(minLength: 0)
                                    Text(r.package)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    Button { car.detectMirrorReceivers() } label: {
                        Text("检测旧接收端")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 18).frame(height: 42)
                            .background(NT.chipBG(scheme),
                                        in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(car.mirrorChecking || !car.connected)
                }
                .padding(.top, 8)
            } label: {
                Text("OsnPlay 等旧接收端说明")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            .padding(18)
        }
    }

    private var linkCard: some View {
        NoctraCard {
            VStack(spacing: 12) {
                TextField("粘贴直链，或抖音/快手/B站分享文字整段", text: $link, axis: .vertical)
                    .lineLimit(2...4)
                    .padding(14)
                    .background(NT.insetBG(scheme),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                HStack(spacing: 0) {
                    ForEach(CarLinkMode.allCases) { m in
                        Button { mode = m } label: {
                            Text(m.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(mode == m ? Color.primary : Color.secondary)
                                .frame(maxWidth: .infinity).frame(height: 38)
                                .background(mode == m ? NT.chipBG(scheme) : Color.clear,
                                            in: Capsule(style: .continuous))
                                .contentShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .glass(in: Capsule(style: .continuous), scheme: scheme)
                Button {
                    // 浏览器模式投原链接；桥接/其他播放器先解析平台链接拿直链
                    if mode == .browser {
                        if let u = LinkResolver.extractURL(from: link) { car.openLink(u, mode: mode) }
                        else { car.openLink(link, mode: mode) }
                    } else {
                        linkHelper.cast(text: link) { r in
                            car.openLink(r.url, mode: mode, title: r.title)
                        }
                    }
                } label: {
                    Label("投到车机", systemImage: "play.tv.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(Color.blue, in: Capsule(style: .continuous))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                LinkResolveStatusView(helper: linkHelper) { original in
                    car.openLink(original, mode: .browser)
                }
                Text("支持 m3u8/mp4 直链，以及抖音、快手、B站分享链接（整段分享文字可直接粘贴，自动解析直链）。默认「桥接全屏」：车机桥接播放器全屏拉流播放，不再被系统拉起浏览器；网页链接选浏览器。链接由车机独立播放，投上去后可切后台随便玩手机，回前台只恢复控制、不打断播放。下方播放控制对桥接播放器有效（暂停/快进快退/音量/停止）。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
        }
    }

    private var playbackCard: some View {
        NoctraCard {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    playBtn("gobackward.10", "快退") { car.key(89, "快退") }
                    playBtn("backward.fill", "上一曲") { car.key(88, "上一曲") }
                    playBtn("playpause.fill", "播放/暂停") { car.key(85, "播放暂停") }
                    playBtn("forward.fill", "下一曲") { car.key(87, "下一曲") }
                    playBtn("goforward.10", "快进") { car.key(90, "快进") }
                }
                HStack(spacing: 10) {
                    playBtn("stop.fill", "停止") { car.key(86, "停止") }
                    playBtn("arrow.uturn.backward", "返回") { car.key(4, "返回") }
                    playBtn("speaker.wave.1.fill", "音量−") { car.key(25, "音量减小") }
                    playBtn("speaker.wave.3.fill", "音量+") { car.key(24, "音量增大") }
                }
            }
            .padding(16)
        }
    }
    private func playBtn(_ icon: String, _ title: String,
                         _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                Text(title).font(.system(size: 11))
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity).frame(height: 62)
            .background(NT.chipBG(scheme),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var historyCard: some View {
        NoctraCard {
            VStack(spacing: 0) {
                ForEach(car.castHistory, id: \.self) { entry in
                    let item = CastHistoryCodec.decode(entry)
                    HStack(spacing: 10) {
                        Button {
                            link = item.url
                            car.openLink(item.url, mode: mode, title: item.title)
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
                        Button { car.deleteHistory(entry) } label: {
                            Image(systemName: "trash").foregroundStyle(.red)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 8)
                    if entry != car.castHistory.last { Divider() }
                }
                Button("清空历史") { car.clearHistory() }
                    .font(.system(size: 14)).foregroundStyle(.red)
                    .frame(maxWidth: .infinity).frame(height: 42)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }
}

/// 系统广播选择器（ReplayKit）：预选本 App 的广播扩展
struct BroadcastPickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(
            frame: CGRect(x: 0, y: 0, width: 60, height: 52))
        picker.preferredExtension = BridgeShared.extensionBundleID
        picker.showsMicrophoneButton = false
        picker.tintColor = .clear
        // 系统按钮图标藏到透明，整块区域可点，文案由上层 Label 显示
        for sub in picker.subviews {
            if let button = sub as? UIButton {
                button.setImage(nil, for: .normal)
                button.tintColor = .clear
            }
        }
        return picker
    }
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {
        uiView.preferredExtension = BridgeShared.extensionBundleID
        uiView.tintColor = .clear
    }
}

// MARK: - 车机遥控器
struct CarRemotePage: View {
    @EnvironmentObject var car: CarModel
    @Environment(\.colorScheme) var scheme
    @State private var remoteMode = 0   // 0 按键 1 触控板
    @State private var keyboardText = ""
    @State private var autoPreview = false
    private let previewTimer = Timer.publish(every: 4, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            PresetBackground()
            ScrollView {
                VStack(spacing: 16) {
                    CarHeader(title: "车机遥控")
                    if !car.connected { CarStateCard() }
                    previewCard
                    modeSegment
                    if remoteMode == 0 {
                        dpad
                    } else {
                        touchpadCard
                    }
                    keyRows
                    Button { car.fixScreenRotation() } label: {
                        Label("屏幕转正", systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(Color.blue, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Button { car.restoreAutoRotation() } label: {
                        Label("恢复自动旋转",
                              systemImage: "arrow.uturn.backward.circle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity).frame(height: 40)
                            .background(NT.chipBG(scheme),
                                        in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Text("转正会锁住方向，竖屏应用可能不再自动转；需要时点「恢复自动旋转」。")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    keyboardCard
                    CarStatusLine()
                }
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 120)
            }
        }
        .onReceive(previewTimer) { _ in
            if autoPreview, car.connected, !car.previewBusy {
                car.refreshPreview()
            }
        }
    }

    /// 车机画面预览（与手机镜像分开）：截图预览，点按映射触控到车机
    private var previewCard: some View {
        NoctraCard {
            VStack(spacing: 10) {
                HStack {
                    Text("车机画面预览").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Toggle("自动刷新", isOn: $autoPreview)
                        .font(.system(size: 14))
                        .fixedSize()
                }
                GeometryReader { geo in
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(NT.insetBG(scheme))
                        if let data = car.previewData, let img = UIImage(data: data) {
                            Image(uiImage: img).resizable().scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 16,
                                                            style: .continuous))
                        } else {
                            VStack(spacing: 6) {
                                Image(systemName: "car.side")
                                    .font(.system(size: 32)).foregroundStyle(.secondary)
                                Text(car.previewBusy ? "刷新中…" : "点刷新看车机画面")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { g in
                        guard car.previewData != nil else { return }
                        let nx = min(max(g.location.x / max(geo.size.width, 1), 0), 1)
                        let ny = min(max(g.location.y / max(geo.size.height, 1), 0), 1)
                        car.tap(x: mapX(nx), y: mapY(ny))
                        if autoPreview {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                                car.refreshPreview()
                            }
                        }
                    })
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                HStack(spacing: 10) {
                    Button { car.refreshPreview() } label: {
                        Label(car.previewBusy ? "刷新中…" : "刷新预览",
                              systemImage: "arrow.clockwise")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 18).frame(height: 46)
                            .background(Color.blue, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Text("点按预览 = 点车机对应位置")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }
            .padding(16)
        }
    }

    private var modeSegment: some View {
        HStack(spacing: 0) {
            segmentBtn(0, "按键遥控")
            segmentBtn(1, "触控板")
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

    // 方向圆盘居中对称，直径与电视版一致
    private var dpad: some View {
        GeometryReader { geo in
            let d = min(geo.size.width - 70, 330)
            let ok = d * 0.38
            let r = (d / 2 + ok / 2) / 2
            ZStack {
                Color.clear.frame(width: d, height: d)
                    .glass(in: Circle(), scheme: scheme)
                Circle().strokeBorder(NT.strokeGradient(scheme), lineWidth: 1)
                    .frame(width: ok + 18, height: ok + 18)
                dpadArrow("chevron.up", 19).offset(y: -r)
                dpadArrow("chevron.down", 20).offset(y: r)
                dpadArrow("chevron.left", 21).offset(x: -r)
                dpadArrow("chevron.right", 22).offset(x: r)
                Button { car.key(23, "OK") } label: {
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
        RepeatButton { car.key(code, "方向键") } label: {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .bold)).foregroundStyle(.primary)
                .frame(width: 84, height: 84)
        }
    }

    private var keyRows: some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                labeledBtn("house.fill", "主页") { car.key(3, "主页") }
                labeledBtn("arrow.uturn.backward", "返回") { car.key(4, "返回") }
                labeledBtn("line.3.horizontal", "菜单") { car.key(82, "菜单") }
                labeledBtn("rectangle.on.rectangle", "最近") { car.key(187, "最近任务") }
            }
            HStack(spacing: 14) {
                repeatLabeledBtn("speaker.wave.1.fill", "音量−") { car.key(25, "音量减小") }
                labeledBtn("speaker.slash.fill", "静音") { car.key(164, "静音") }
                repeatLabeledBtn("speaker.wave.3.fill", "音量+") { car.key(24, "音量增大") }
                labeledBtn("moon.fill", "息屏") { car.key(223, "息屏") }
            }
            HStack(spacing: 14) {
                labeledBtn("backward.fill", "上一曲") { car.key(88, "上一曲") }
                labeledBtn("playpause.fill", "播放") { car.key(85, "播放暂停") }
                labeledBtn("forward.fill", "下一曲") { car.key(87, "下一曲") }
                labeledBtn("sun.max.fill", "唤醒") { car.key(224, "唤醒") }
            }
        }
        .frame(maxWidth: .infinity)
    }
    private func labeledBtn(_ icon: String, _ title: String,
                            _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                Text(title).font(.system(size: 11))
            }
            .foregroundStyle(.primary)
            .frame(width: 76, height: 76)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(in: Circle(), scheme: scheme)
    }
    private func repeatLabeledBtn(_ icon: String, _ title: String,
                                  _ action: @escaping () -> Void) -> some View {
        RepeatButton(interval: 0.25, action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                Text(title).font(.system(size: 11))
            }
            .foregroundStyle(.primary)
            .frame(width: 76, height: 76)
            .contentShape(Circle())
        }
        .glass(in: Circle(), scheme: scheme)
    }

    // 触控板：按车机实际分辨率映射，点按/长按/滑动
    private var touchpadCard: some View {
        NoctraCard {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(NT.insetBG(scheme))
                    CarTouchPad(
                        onTap: { p in car.tap(x: mapX(p.x), y: mapY(p.y)) },
                        onLongPress: { p in car.longPress(x: mapX(p.x), y: mapY(p.y)) },
                        onSwipe: { a, b, ms in
                            car.swipe(x1: mapX(a.x), y1: mapY(a.y),
                                      x2: mapX(b.x), y2: mapY(b.y), durationMs: ms)
                        })
                    VStack(spacing: 6) {
                        Image(systemName: "hand.draw")
                            .font(.system(size: 34)).foregroundStyle(.secondary)
                        Text("点按 · 长按 · 滑动")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .allowsHitTesting(false)
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                Text("按车机分辨率 \(car.screenW)×\(car.screenH) 映射")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(16)
        }
    }
    private func mapX(_ v: CGFloat) -> Int {
        Int(min(max(v, 0), 1) * CGFloat(max(car.screenW - 1, 0)))
    }
    private func mapY(_ v: CGFloat) -> Int {
        Int(min(max(v, 0), 1) * CGFloat(max(car.screenH - 1, 0)))
    }

    private var keyboardCard: some View {
        NoctraCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("键盘输入").font(.system(size: 16, weight: .semibold))
                HStack(spacing: 10) {
                    TextField("英文/数字发到车机", text: $keyboardText)
                        .padding(.horizontal, 14).frame(height: 48)
                        .background(NT.insetBG(scheme),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button {
                        car.sendText(keyboardText)
                        keyboardText = ""
                    } label: {
                        Text("发送").font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 68, height: 48)
                            .background(Color.blue, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 10) {
                    chip("删除") { car.key(67, "删除") }
                    chip("回车") { car.key(66, "回车") }
                    chip("空格") { car.key(62, "空格") }
                }
                Text("中文不能直发（车机 input 限制），请用车机输入法或语音。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(18)
        }
    }
    private func chip(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(.primary)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(NT.chipBG(scheme), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// 触控板手势：归一化坐标回调
struct CarTouchPad: UIViewRepresentable {
    var onTap: (CGPoint) -> Void
    var onLongPress: (CGPoint) -> Void
    var onSwipe: (CGPoint, CGPoint, Int) -> Void
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        v.addGestureRecognizer(pan)
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    final class Coordinator: NSObject {
        var parent: CarTouchPad
        var start: CGPoint = .zero
        var startTime = Date()
        init(parent: CarTouchPad) { self.parent = parent }
        private func norm(_ p: CGPoint, _ v: UIView) -> CGPoint {
            CGPoint(x: v.bounds.width > 0 ? p.x / v.bounds.width : 0,
                    y: v.bounds.height > 0 ? p.y / v.bounds.height : 0)
        }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            let p = g.location(in: v)
            switch g.state {
            case .began:
                start = p; startTime = Date()
            case .ended:
                let dt = Date().timeIntervalSince(startTime)
                let dist = hypot(p.x - start.x, p.y - start.y)
                if dist < 12 {
                    if dt >= 0.5 { parent.onLongPress(norm(start, v)) }
                    else { parent.onTap(norm(start, v)) }
                } else {
                    let ms = Int(min(max(dt, 0.08), 1.2) * 1000)
                    parent.onSwipe(norm(start, v), norm(p, v), ms)
                }
            default:
                break
            }
        }
    }
}

// MARK: - 车机应用管理
struct CarAppsPage: View {
    @EnvironmentObject var car: CarModel
    @Environment(\.colorScheme) var scheme
    @State private var search = ""
    @State private var onlyThirdParty = false
    @State private var expanded: String?
    @State private var confirmKey: String?

    private var filtered: [CarApp] {
        car.apps.filter { app in
            if onlyThirdParty, app.isSystem { return false }
            if search.isEmpty { return true }
            return app.displayName.localizedCaseInsensitiveContains(search)
                || app.package.localizedCaseInsensitiveContains(search)
                || app.versionName.localizedCaseInsensitiveContains(search)
                || app.versionCode.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        ZStack {
            PresetBackground()
            ScrollView {
                VStack(spacing: 14) {
                    CarHeader(title: "车机应用")
                    if !car.connected { CarStateCard() }
                    HStack(spacing: 10) {
                        TextField("搜索应用名、包名或版本号", text: $search)
                            .padding(.horizontal, 14).frame(height: 48)
                            .background(NT.insetBG(scheme),
                                        in: RoundedRectangle(cornerRadius: 16,
                                                             style: .continuous))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Button { car.loadApps() } label: {
                            Label(car.appsLoading ? "读取中" : "刷新",
                                  systemImage: "arrow.clockwise")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16).frame(height: 48)
                                .background(Color.blue, in: Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous),
                           scheme: scheme)
                    .padding(10)
                    Toggle("只看第三方应用", isOn: $onlyThirdParty)
                        .font(.system(size: 15))
                        .padding(.horizontal, 6)
                    if !car.appsNameStatus.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(car.appsNameStatus)
                                .font(.footnote).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 6)
                    }
                    CarStatusLine()
                    if car.apps.isEmpty {
                        NoctraCard {
                            Text(car.appsLoading ? "正在读取车机应用…"
                                 : "还没读应用列表，连接车机后点刷新")
                                .font(.system(size: 15)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 90)
                                .padding(18)
                        }
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(filtered) { app in
                                appRow(app)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 120)
            }
        }
        .onAppear {
            if car.connected, car.apps.isEmpty, !car.appsLoading { car.loadApps() }
        }
    }

    private func appRow(_ app: CarApp) -> some View {
        NoctraCard(radius: 22) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        expanded = expanded == app.package ? nil : app.package
                        confirmKey = nil
                    }
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(LinearGradient(
                                colors: app.isSystem ? [.gray, .secondary] : [.teal, .green],
                                startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 44, height: 44)
                            Image(systemName: app.isSystem ? "gearshape.fill" : "app.fill")
                                .foregroundStyle(.white).font(.system(size: 18))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.displayName)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Text("\(app.package) · \(app.categoryText)"
                                 + (app.nameIsBuiltin ? " · 内置对照名" : ""))
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            if !app.versionText.isEmpty {
                                Text("版本 \(app.versionText)")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: expanded == app.package
                              ? "chevron.up" : "chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if expanded == app.package {
                    Divider().padding(.horizontal, 14)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            actionChip("打开", .blue) { car.openApp(app) }
                            actionChip("强停", .orange) {
                                confirmKey = "\(app.package)|stop"
                            }
                            actionChip("清缓存", .teal) {
                                confirmKey = "\(app.package)|cache"
                            }
                        }
                        HStack(spacing: 8) {
                            actionChip("清数据", .red) {
                                confirmKey = "\(app.package)|data"
                            }
                            if app.isSystem {
                                Text("系统应用不卸载")
                                    .font(.footnote).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity).frame(height: 42)
                                    .background(NT.chipBG(scheme),
                                                in: Capsule(style: .continuous))
                            } else {
                                actionChip("卸载", .red) {
                                    confirmKey = "\(app.package)|uninstall"
                                }
                            }
                            // 第三槽占位：与第一行 3 等宽对齐，左右边距对称
                            Color.clear.frame(maxWidth: .infinity).frame(height: 42)
                        }
                        if let key = confirmKey, key.hasPrefix(app.package + "|") {
                            confirmRow(app: app,
                                       action: String(key.dropFirst(app.package.count + 1)))
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    private func actionChip(_ title: String, _ color: Color,
                            _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(color)
                .frame(maxWidth: .infinity).frame(height: 42)
                .background(NT.chipBG(scheme), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// 二次确认贴着对应行展开
    private func confirmRow(app: CarApp, action: String) -> some View {
        let text: String = {
            switch action {
            case "stop": return "确认强停 \(app.displayName)？"
            case "cache": return "确认清 \(app.displayName) 的缓存？"
            case "data": return "确认清 \(app.displayName) 的全部数据？登录和设置会没。"
            case "uninstall": return "确认卸载 \(app.displayName)？"
            default: return "确认操作？"
            }
        }()
        return VStack(alignment: .leading, spacing: 10) {
            Text(text).font(.system(size: 14, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("取消") { confirmKey = nil }
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary)
                    .frame(maxWidth: .infinity).frame(height: 42)
                    .background(NT.chipBG(scheme), in: Capsule(style: .continuous))
                Button("确认") {
                    confirmKey = nil
                    switch action {
                    case "stop": car.forceStop(app)
                    case "cache": car.clearCache(app)
                    case "data": car.clearData(app)
                    case "uninstall": car.uninstall(app)
                    default: break
                    }
                }
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 42)
                .background(Color.red, in: Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(NT.insetBG(scheme),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - 车机我的
struct CarMyPage: View {
    @EnvironmentObject var car: CarModel
    @Environment(\.colorScheme) var scheme
    @AppStorage("bgPreset") private var presetRaw = BgPreset.black.rawValue
    @Binding var showADB: Bool
    @State private var showDiag = false

    var body: some View {
        ZStack {
            PresetBackground()
            ScrollView {
                VStack(spacing: 14) {
                    CarHeader(title: "我的")
                    CarStateCard()
                    SectionLabel(text: "连接车机")
                    CarConnectCard()
                    CarStatusLine()
                    SectionLabel(text: "工具")
                    Button { showADB = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "terminal.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.primary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("ADB 命令")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text("在车机 shell 里执行命令，看输出和退出码")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.secondary)
                        }
                        .padding(18)
                        .contentShape(RoundedRectangle(cornerRadius: 28,
                                                       style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous),
                           scheme: scheme)
                    SectionLabel(text: "背景")
                    backgroundPicker
                    SectionLabel(text: "车机信息")
                    NoctraCard {
                        VStack(spacing: 0) {
                            carInfoRow("型号", car.model)
                            Divider()
                            carInfoRow("Android", car.androidVersion.isEmpty ? ""
                                       : "\(car.androidVersion)（SDK \(car.sdkVersion)）")
                            Divider()
                            carInfoRow("分辨率", car.resolution)
                            Divider()
                            carInfoRow("密度", car.density)
                            Divider()
                            carInfoRow("存储", car.storageText)
                            Divider()
                            carInfoRow("电量", car.batteryText)
                            Divider()
                            carInfoRow("IP", car.carIP)
                            HStack(spacing: 10) {
                                Button { car.refreshInfo() } label: {
                                    Text("刷新信息")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, 18).frame(height: 46)
                                        .background(NT.chipBG(scheme),
                                                    in: Capsule(style: .continuous))
                                }
                                .buttonStyle(.plain)
                                Spacer(minLength: 0)
                            }
                            .padding(.top, 12)
                        }
                        .padding(.horizontal, 18).padding(.vertical, 8)
                    }
                    NoctraCard {
                        DisclosureGroup(isExpanded: $showDiag) {
                            ScrollView {
                                Text(car.diag.isEmpty ? "暂无日志"
                                     : car.diag.joined(separator: "\n"))
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(height: 260)
                        } label: {
                            Text("诊断日志").font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                        .padding(18)
                        if showDiag {
                            Button {
                                UIPasteboard.general.string = car.diag.joined(separator: "\n")
                                car.setStatus("诊断日志已复制")
                            } label: {
                                Label("复制日志", systemImage: "doc.on.doc")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity).frame(height: 46)
                                    .background(Color.blue, in: Capsule(style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 18).padding(.bottom, 18)
                        }
                    }
                    Text("小智多屏 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")（\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")）· 车机走局域网无线 ADB · 授权密钥只存 iPhone Keychain")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 120)
            }
        }
    }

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
                                            RoundedRectangle(cornerRadius: 18,
                                                             style: .continuous)
                                                .strokeBorder(presetRaw == p.rawValue
                                                              ? NT.spark
                                                              : Color.white.opacity(0.18),
                                                              lineWidth: presetRaw == p.rawValue
                                                              ? 2.5 : 1))
                                    if presetRaw == p.rawValue {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 18))
                                            .foregroundStyle(NT.spark)
                                            .padding(6)
                                    }
                                }
                                Text(p.title)
                                    .font(.system(size: 12,
                                                  weight: presetRaw == p.rawValue
                                                  ? .semibold : .regular))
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
}

// MARK: - 车机截屏
struct CarScreenshotSheet: View {
    @EnvironmentObject var car: CarModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var scheme
    @State private var showShare = false
    @State private var note = ""
    var body: some View {
        NavigationStack {
            ZStack {
                PresetBackground()
                VStack(spacing: 16) {
                    SheetHeader(title: "车机截屏")
                    if let data = car.screenshotData, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        HStack(spacing: 12) {
                            Button {
                                UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                                note = "已保存到相册"
                            } label: {
                                Label("保存相册", systemImage: "square.and.arrow.down")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 20).frame(height: 48)
                                    .background(Color.blue, in: Capsule(style: .continuous))
                            }
                            .buttonStyle(.plain)
                            Button { showShare = true } label: {
                                Label("分享", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 20).frame(height: 48)
                                    .background(NT.chipBG(scheme),
                                                in: Capsule(style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        .sheet(isPresented: $showShare) { ShareSheet(items: [image]) }
                    } else {
                        NoctraCard {
                            Text("截屏数据还没到").foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 200)
                        }
                    }
                    if !note.isEmpty {
                        Text(note).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 20).padding(.top, 8)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        }
        .presetScheme()
    }
}

// MARK: - 车机安装 APK
struct CarInstallSheet: View {
    @EnvironmentObject var car: CarModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var scheme
    @State private var showImporter = false
    @State private var apkURL: URL?
    @State private var fileName = ""
    @State private var parseNote = ""

    var body: some View {
        NavigationStack {
            ZStack {
                PresetBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        SheetHeader(title: "安装到车机")
                        if !car.connected { CarStateCard() }
                        SectionLabel(text: "APK 文件")
                        Button { showImporter = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "doc.zipper")
                                    .font(.system(size: 22)).foregroundStyle(.blue)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(fileName.isEmpty ? "选择 APK 文件" : fileName)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1).minimumScaleFactor(0.7)
                                    Text(parseNote.isEmpty ? "从 iPhone 文件里选" : parseNote)
                                        .font(.footnote).foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.secondary)
                            }
                            .padding(18)
                            .contentShape(RoundedRectangle(cornerRadius: 28,
                                                           style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous),
                               scheme: scheme)
                        if car.busy || !car.installStatus.isEmpty {
                            NoctraCard {
                                VStack(alignment: .leading, spacing: 10) {
                                    ProgressView(value: car.installProgress)
                                        .tint(NT.spark)
                                    Text(car.installStatus)
                                        .font(.system(size: 14))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(18)
                            }
                        }
                        Button {
                            guard let apkURL else {
                                parseNote = "先选 APK 文件"
                                return
                            }
                            car.installAPK(file: apkURL,
                                           displayName: fileName.isEmpty ? "APK" : fileName)
                        } label: {
                            Label("推送并安装到车机", systemImage: "tray.and.arrow.up.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(maxWidth: .infinity).frame(height: 54)
                                .background(apkURL == nil ? Color.gray : Color.blue,
                                            in: Capsule(style: .continuous))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .disabled(apkURL == nil || car.busy)
                        CarStatusLine()
                        Text("APK 先推送到车机 /data/local/tmp 再安装，进度和失败原因都会显示；OSN 若限制侧载会明确报错。")
                            .font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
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
                    pickAPK(url)
                case .failure(let e):
                    parseNote = "选文件失败：\(e.localizedDescription)"
                }
            }
        }
        .presetScheme()
    }

    private func pickAPK(_ url: URL) {
        fileName = url.lastPathComponent
        parseNote = "读取中…"
        DispatchQueue.global(qos: .userInitiated).async {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                // 拷到临时目录，推送时不再依赖安全作用域
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("car-install-\(UUID().uuidString).apk")
                try FileManager.default.copyItem(at: url, to: tmp)
                var note = ""
                if let info = try? APKParser.parse(file: tmp) {
                    var bits: [String] = []
                    if let p = info.package { bits.append("包名 \(p)") }
                    if let vn = info.versionName { bits.append("版本 \(vn)") }
                    if let vc = info.versionCode { bits.append("versionCode \(vc)") }
                    note = bits.isEmpty ? "已选文件" : bits.joined(separator: " · ")
                } else {
                    note = "已选文件（包名没解析出来，不影响安装）"
                }
                DispatchQueue.main.async {
                    apkURL = tmp
                    parseNote = note
                }
            } catch {
                DispatchQueue.main.async {
                    parseNote = "读取 APK 失败：\(error.localizedDescription)"
                }
            }
        }
    }
}
