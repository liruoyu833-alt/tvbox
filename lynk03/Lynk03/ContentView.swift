import SwiftUI
import CoreMotion

struct ContentView: View {
    @State private var status: VehicleStatus = .demo
    @State private var isDemo = true
    @State private var credentials: LynkCredentials = .load()
    @State private var showSettings = false
    @State private var showLogin = false
    @State private var alertMessage: String?
    @State private var heroMode: HeroMode = .photo
    @State private var carAngle: Double = -0.6
    @State private var isDraggingCar = false
    @State private var lastDragX: CGFloat = 0
    @StateObject private var motion = MotionTilt()

    enum HeroMode: String, CaseIterable {
        case photo = "实车"
        case model3D = "3D 车模"
    }

    private let accent = Color(red: 1, green: 0.42, blue: 0)
    private let spinTimer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            ambientBackground
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    topBar
                    heroCard
                    if isDemo { demoBanner }
                    fuelCard
                    gridCards
                    tireCard
                    doorsCard
                    locationCard
                    controlCard
                    footerNote
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .onAppear { motion.start() }
        .onDisappear { motion.stop() }
        .onReceive(spinTimer) { _ in
            if heroMode == .model3D && !isDraggingCar {
                carAngle += 0.004
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(credentials: $credentials)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showLogin) {
            LoginView(credentials: $credentials)
                .preferredColorScheme(.dark)
        }
        .alert("提示", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private func refresh() async {
        let client = LynkAPIClient(credentials: credentials)
        do {
            status = try await client.fetchVehicleStatus()
            isDemo = false
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    // MARK: - 背景与顶栏

    private var ambientBackground: some View {
        ZStack {
            Color(red: 0.03, green: 0.035, blue: 0.05)
            RadialGradient(colors: [accent.opacity(0.34), .clear],
                           center: UnitPoint(x: 0.85, y: 0.02),
                           startRadius: 10, endRadius: 430)
            RadialGradient(colors: [Color(red: 0.1, green: 0.6, blue: 0.85).opacity(0.26), .clear],
                           center: UnitPoint(x: 0.05, y: 0.42),
                           startRadius: 10, endRadius: 460)
            RadialGradient(colors: [Color.purple.opacity(0.16), .clear],
                           center: UnitPoint(x: 0.9, y: 0.95),
                           startRadius: 10, endRadius: 420)
        }
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("领克 03")
                    .font(.system(.title2, design: .rounded).bold())
                Text(status.engineRunning == true ? "发动机运行中" : "已熄火 · 停车中")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.62))
            }
            Spacer()
            glassCircleButton("person.crop.circle") { showLogin = true }
            glassCircleButton("arrow.clockwise") { Task { await refresh() } }
            glassCircleButton("gearshape") { showSettings = true }
        }
    }

    private func glassCircleButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 40, height: 40)
        }
        .buttonStyle(.plain)
        .glassSurface(radius: 20, interactive: true)
    }

    // MARK: - 主视觉（实车图 / 3D 车模）

    private var heroCard: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                if heroMode == .photo {
                    photoHero
                } else {
                    modelHero
                }
                LinearGradient(colors: [.clear, .black.opacity(0.72)],
                               startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
                heroOverlay
            }
            .frame(height: 252)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)

            heroToggle
                .padding(.top, 12)
        }
    }

    private var photoHero: some View {
        GeometryReader { geo in
            if let uiImage = Self.loadHeroImage() {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width + 28, height: geo.size.height + 18)
                    .offset(x: -14 + motion.tilt.width, y: -9 + motion.tilt.height)
                    .clipped()
            } else {
                ZStack {
                    LinearGradient(colors: [Color(white: 0.16), Color(white: 0.05)],
                                   startPoint: .top, endPoint: .bottom)
                    Image(systemName: "car.side.fill")
                        .font(.system(size: 90))
                        .foregroundStyle(.white.opacity(0.25))
                }
            }
        }
    }

    private static let heroImage: UIImage? = {
        guard let data = Data(base64Encoded: HeroImageData.base64) else { return nil }
        return UIImage(data: data)
    }()

    private static func loadHeroImage() -> UIImage? { heroImage }

    private var modelHero: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.08, blue: 0.11),
                                    Color(red: 0.02, green: 0.02, blue: 0.035)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [accent.opacity(0.20), .clear],
                           center: .center, startRadius: 20, endRadius: 260)
            Car3DView(angle: $carAngle)
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            isDraggingCar = true
                            carAngle += Double(value.translation.width - lastDragX) * 0.012
                            lastDragX = value.translation.width
                        }
                        .onEnded { _ in
                            isDraggingCar = false
                            lastDragX = 0
                        }
                )
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Label("拖动旋转", systemImage: "rotate.3d")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .glassSurface(radius: 14)
                }
            }
            .padding(12)
            .allowsHitTesting(false)
        }
    }

    private var heroOverlay: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                statusChip(status.doorsLocked == true ? "已锁车" : "未锁车",
                           icon: status.doorsLocked == true ? "lock.fill" : "lock.open.fill",
                           tint: status.doorsLocked == true ? .green : .red)
                statusChip(status.engineRunning == true ? "运行中" : "已熄火",
                           icon: "power",
                           tint: status.engineRunning == true ? accent : .white)
                if let mins = status.parkedMinutes {
                    statusChip("停 \(mins / 60)h \(mins % 60)m", icon: "parkingsign", tint: .white)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("2023 款领克 03")
                    .font(.system(.title3, design: .rounded).bold())
                Text("续航 \(status.rangeKm.map(String.init) ?? "--") km")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(16)
        .allowsHitTesting(false)
    }

    private func statusChip(_ title: String, icon: String, tint: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.caption.bold())
            .foregroundStyle(tint == .white ? .white : tint)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .glassSurface(radius: 16)
    }

    private var heroToggle: some View {
        HStack(spacing: 4) {
            ForEach(HeroMode.allCases, id: \.self) { mode in
                Button {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                        heroMode = mode
                    }
                } label: {
                    Text(mode.rawValue)
                        .font(.subheadline.bold())
                        .foregroundStyle(heroMode == mode ? .black : .white.opacity(0.8))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if heroMode == mode {
                                Capsule().fill(.white.opacity(0.92))
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassSurface(radius: 24, interactive: true)
    }

    // MARK: - 数据卡片

    private var demoBanner: some View {
        Label("演示数据 · 车况接口接通后自动显示真实数据", systemImage: "info.circle.fill")
            .font(.footnote)
            .foregroundStyle(accent)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .glassSurface(radius: 20)
    }

    private var fuelCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Label("油量", systemImage: "fuelpump.fill")
                    .font(.headline)
                Spacer()
                Text(status.fuelPercent.map { "\(Int($0))" } ?? "--")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                Text("%")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.6))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule()
                        .fill(LinearGradient(colors: [accent, Color(red: 1, green: 0.75, blue: 0.2)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * CGFloat(min(max((status.fuelPercent ?? 0) / 100, 0), 1)))
                        .shadow(color: accent.opacity(0.65), radius: 8)
                }
            }
            .frame(height: 10)
            HStack {
                Label("续航 \(status.rangeKm.map(String.init) ?? "--") km", systemImage: "road.lanes")
                Spacer()
                Label("总里程 \(status.odometerKm.map(String.init) ?? "--") km", systemImage: "gauge.open.with.lines.needle.33percent")
            }
            .font(.subheadline)
            .foregroundStyle(.white.opacity(0.72))
        }
        .padding(18)
        .glassSurface(radius: 26)
    }

    private var gridCards: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                  spacing: 12) {
            metric("今日里程", status.todayKm.map { String(format: "%.1f km", $0) } ?? "--", "road.lanes")
            metric("小计里程", status.tripMeter1Km.map { String(format: "%.1f km", $0) } ?? "--", "gauge.with.dots.needle.33percent")
            metric("12V 电压", status.batteryVoltage.map { String(format: "%.1f V", $0) } ?? "--", "battery.100percent")
            metric("保养剩余", status.maintenanceKmLeft.map { "\($0) km" } ?? "--", "wrench.and.screwdriver")
            metric("水温", status.coolantTempC.map { "\($0) ℃" } ?? "--", "thermometer.medium")
            metric("车速", status.speedKmh.map { "\($0) km/h" } ?? "--", "speedometer")
        }
    }

    private func metric(_ title: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.62))
            Text(value)
                .font(.system(.title3, design: .rounded).bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassSurface(radius: 24)
    }

    private var tireCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("胎压", systemImage: "circle.dashed").font(.headline)
            HStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { i in
                    let warning = status.tireWarning.indices.contains(i) && status.tireWarning[i]
                    VStack(spacing: 5) {
                        Text(["左前", "右前", "左后", "右后"][i])
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.62))
                        Text(status.tirePressureKpa.indices.contains(i)
                             ? "\(status.tirePressureKpa[i])" : "--")
                            .font(.system(.title3, design: .rounded).bold())
                            .foregroundStyle(warning ? .red : .white)
                        Text("kPa")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(.white.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(warning ? Color.red.opacity(0.6) : .white.opacity(0.10))
                    )
                }
            }
        }
        .padding(18)
        .glassSurface(radius: 26)
    }

    private var doorsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("门锁车窗", systemImage: "lock.fill").font(.headline)
                Spacer()
                Text(status.doorsLocked == true ? "已锁车" : "未锁车")
                    .font(.subheadline.bold())
                    .foregroundStyle(status.doorsLocked == true ? .green : .red)
            }
            HStack(spacing: 8) {
                stateChip("车门", open: status.doorOpen.contains(true))
                stateChip("车窗", open: status.windowOpen.contains(true))
                stateChip("后备箱", open: status.trunkOpen == true)
                stateChip("天窗", open: status.sunroofOpen == true)
            }
        }
        .padding(18)
        .glassSurface(radius: 26)
    }

    private func stateChip(_ title: String, open: Bool) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(open ? Color.red : Color.green)
                .frame(width: 7, height: 7)
                .shadow(color: open ? .red : .green, radius: 4)
            Text("\(title) \(open ? "开" : "关")")
                .font(.caption.bold())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(.white.opacity(0.07), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.10)))
    }

    private var locationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("停车位置", systemImage: "mappin.and.ellipse").font(.headline)
            Text(status.address ?? "--")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
            if let mins = status.parkedMinutes {
                Text("已停 \(mins / 60) 小时 \(mins % 60) 分钟")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.58))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glassSurface(radius: 26)
    }

    private var controlCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("远程控制", systemImage: "key.fill").font(.headline)
            HStack(spacing: 10) {
                controlButton("锁车", "lock.fill")
                controlButton("解锁", "lock.open.fill")
                controlButton("启动", "power")
                controlButton("空调", "snowflake")
            }
            Text("第二阶段功能：只读车况跑通后再接控车指令。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(18)
        .glassSurface(radius: 26)
    }

    private func controlButton(_ title: String, _ icon: String) -> some View {
        Button {
            alertMessage = "控车功能在第二阶段接通，先把只读车况跑通。"
        } label: {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption.bold())
            }
            .foregroundStyle(.white.opacity(0.85))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .buttonStyle(.plain)
        .glassSurface(radius: 20, interactive: true)
    }

    private var footerNote: some View {
        Text("个人自用 · 数据只存本机")
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.38))
            .padding(.top, 4)
    }
}

// MARK: - 液态玻璃

extension View {
    /// iOS 26+ 用原生 Liquid Glass，低版本回退到毛玻璃材质。
    @ViewBuilder
    func glassSurface(radius: CGFloat, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if interactive {
                self.glassEffect(.regular.interactive(), in: .rect(cornerRadius: radius))
            } else {
                self.glassEffect(.regular, in: .rect(cornerRadius: radius))
            }
        } else {
            self
                .background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.08)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.28), radius: 14, y: 8)
        }
    }
}

// MARK: - 陀螺仪视差

final class MotionTilt: ObservableObject {
    @Published var tilt: CGSize = .zero
    private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let roll = motion.attitude.roll
            let pitch = motion.attitude.pitch
            let x = max(-10, min(10, roll * 14))
            let y = max(-6, min(6, (pitch - 0.7) * 10))
            self.tilt = CGSize(width: x, height: y)
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}

// MARK: - Login

struct LoginView: View {
    @Binding var credentials: LynkCredentials
    @Environment(\.dismiss) private var dismiss
    @State private var phone = ""
    @State private var code = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("领克账号登录") {
                    TextField("手机号", text: $phone)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                    HStack {
                        TextField("短信验证码", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                        Button("获取验证码") {
                            message = "短信接口端点待实测确认，确认后这里就能直接登录。"
                        }
                    }
                }
                Section {
                    Button("登录") {
                        message = "登录请求体字段待实测确认，确认后接通。凭据只存本机钥匙串。"
                    }
                    .frame(maxWidth: .infinity)
                } footer: {
                    Text("验证码和凭据只在本机使用，不要发给任何人。")
                }
                if let message {
                    Section { Text(message).font(.footnote).foregroundStyle(.orange) }
                }
            }
            .navigationTitle("登录")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { phone = credentials.phone }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Binding var credentials: LynkCredentials
    @Environment(\.dismiss) private var dismiss
    @State private var draft: LynkCredentials = .load()

    var body: some View {
        NavigationStack {
            Form {
                Section("账号") {
                    TextField("手机号", text: $draft.phone).keyboardType(.phonePad)
                    TextField("deviceId", text: $draft.deviceId)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    SecureField("refreshToken", text: $draft.refreshToken)
                }
                Section("签名参数") {
                    TextField("登录密钥 ID", text: $draft.loginKeyId).keyboardType(.numberPad)
                    SecureField("登录密钥", text: $draft.loginKey)
                    SecureField("车辆接口签名密钥（32位十六进制）", text: $draft.vehicleSignKey)
                    SecureField("续期访问码（可选）", text: $draft.appCode)
                }
                Section {
                    Button("保存到钥匙串") {
                        credentials = draft
                        draft.save()
                        dismiss()
                    }
                    Button("清除全部凭据", role: .destructive) {
                        LynkCredentials.clear()
                        credentials = LynkCredentials()
                        draft = LynkCredentials()
                    }
                } footer: {
                    Text("全部只存本机钥匙串，不上传。签名参数来源待实测确认后补充说明。")
                }
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
