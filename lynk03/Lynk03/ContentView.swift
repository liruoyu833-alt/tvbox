import SwiftUI
import CoreMotion
import Charts
import MapKit
import CoreLocation

// v0.6：官方 3D 车模（WKWebView + three.js）+ 小八式功能界面。
// 橙色液态玻璃四栏 UI 不变，车辆页接真实车况（LynkAPIClient）。
// 未登录或未填 GRIC 签名密钥时显示演示数据并提示；行程/用油图表仍为演示。
// 控车动作仍为第二阶段占位（动作码按小八车控清单预留）。

struct ContentView: View {
    @State private var status: VehicleStatus = .demo
    @State private var isDemo = true
    @State private var credentials: LynkCredentials = .load()
    @State private var showSettings = false
    @State private var showLogin = false
    @State private var showClimate = false
    @State private var alertMessage: String?
    @State private var tab: Tab = .vehicle
    @State private var heroMode: HeroMode = .model3D
    @State private var carAngle: Double = -0.65
    @State private var isDraggingCar = false
    @State private var lastDragX: CGFloat = 0
    @State private var isRefreshing = false
    @State private var warmCabin = false
    @State private var sentryMode = false
    @State private var carPaint: CarPaint = CarPaint.all[1]
    @State private var carTrim: CarTrim = CarTrim.all[0]
    @State private var carModelProgress: Double = 0
    @State private var carModelReady = false
    @State private var carModelFailed = false
    @State private var carModelError = ""
    @State private var carModelAttempt = 0
    @State private var showWidgetInfo = false
    @StateObject private var motion = MotionTilt()

    enum Tab: String, CaseIterable {
        case vehicle = "车辆"
        case trips = "行程"
        case fuel = "用油"
        case functions = "功能"

        var icon: String {
            switch self {
            case .vehicle: return "car.fill"
            case .trips: return "point.topleft.down.to.point.bottomright.curvepath"
            case .fuel: return "fuelpump.fill"
            case .functions: return "slider.horizontal.3"
            }
        }
    }

    enum HeroMode: String, CaseIterable {
        case model3D = "3D 车模"
        case photo = "实车"
    }

    private let green = Color(red: 0.13, green: 0.88, blue: 0.42)
    private let spinTimer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack(alignment: .bottom) {
            ambientBackground
            Group {
                switch tab {
                case .vehicle: vehiclePage
                case .trips: tripsPage
                case .fuel: fuelPage
                case .functions: functionsPage
                }
            }
            tabBar
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .onAppear {
            motion.start()
            if credentials.isConfigured && isDemo {
                Task { await refresh(silent: true) }
            }
        }
        .onDisappear { motion.stop() }
        .onReceive(spinTimer) { _ in
            if tab == .vehicle && heroMode == .model3D && !isDraggingCar {
                carAngle += 0.0035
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
        .sheet(isPresented: $showClimate) {
            ClimateView()
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showWidgetInfo) {
            WidgetInfoView()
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

    @MainActor
    private func refresh(silent: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let client = LynkAPIClient(credentials: credentials)
        client.onCredentialsChanged = { credentials = $0 }
        do {
            var fresh = try await client.fetchVehicleStatus()
            credentials = client.credentials
            if let lat = fresh.latitude, let lon = fresh.longitude {
                fresh.address = await Self.reverseGeocode(latitude: lat, longitude: lon)
                    ?? String(format: "%.5f, %.5f", lat, lon)
            }
            status = fresh
            isDemo = false
        } catch {
            credentials = client.credentials
            if !silent {
                alertMessage = error.localizedDescription
            }
        }
    }

    /// WGS-84 → GCJ-02（国内地图坐标系），地图标注与逆地理编码用。
    static func gcjCoordinate(latitude: Double, longitude: Double) -> CLLocationCoordinate2D {
        let a = 6378245.0, ee = 0.00669342162296594323
        func transformLat(_ x: Double, _ y: Double) -> Double {
            var ret = -100 + 2 * x + 3 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
            ret += (20 * sin(6 * x * .pi) + 20 * sin(2 * x * .pi)) * 2 / 3
            ret += (20 * sin(y * .pi) + 40 * sin(y / 3 * .pi)) * 2 / 3
            ret += (160 * sin(y / 12 * .pi) + 320 * sin(y * .pi / 30)) * 2 / 3
            return ret
        }
        func transformLon(_ x: Double, _ y: Double) -> Double {
            var ret = 300 + x + 2 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
            ret += (20 * sin(6 * x * .pi) + 20 * sin(2 * x * .pi)) * 2 / 3
            ret += (20 * sin(x * .pi) + 40 * sin(x / 3 * .pi)) * 2 / 3
            ret += (150 * sin(x / 12 * .pi) + 300 * sin(x / 30 * .pi)) * 2 / 3
            return ret
        }
        guard longitude > 72.004, longitude < 137.8347,
              latitude > 0.8293, latitude < 55.8271 else {
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
        var dLat = transformLat(longitude - 105, latitude - 35)
        var dLon = transformLon(longitude - 105, latitude - 35)
        let radLat = latitude / 180 * .pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180) / ((a * (1 - ee)) / (magic * sqrtMagic) * .pi)
        dLon = (dLon * 180) / (a / sqrtMagic * cos(radLat) * .pi)
        return CLLocationCoordinate2D(latitude: latitude + dLat, longitude: longitude + dLon)
    }

    private static func reverseGeocode(latitude: Double, longitude: Double) async -> String? {
        let coordinate = gcjCoordinate(latitude: latitude, longitude: longitude)
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first else {
            return nil
        }
        let parts = [placemark.locality, placemark.subLocality, placemark.thoroughfare,
                     placemark.subThoroughfare, placemark.name]
            .compactMap { $0 }.filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = parts.filter { seen.insert($0).inserted }
        return unique.isEmpty ? nil : unique.joined(separator: " ")
    }

    private func phase2(_ name: String) {
        alertMessage = "\(name) 在第二阶段接通，先把只读车况跑通。"
    }

    // MARK: - 背景与底栏

    private var ambientBackground: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.98, green: 0.42, blue: 0.02),
                    Color(red: 0.85, green: 0.30, blue: 0.03),
                    Color(red: 0.42, green: 0.16, blue: 0.05),
                    Color(red: 0.10, green: 0.06, blue: 0.04)
                ],
                startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.yellow.opacity(0.35), .clear],
                           center: UnitPoint(x: 0.5, y: 0.05),
                           startRadius: 10, endRadius: 420)
            RadialGradient(colors: [Color.black.opacity(0.35), .clear],
                           center: UnitPoint(x: 0.5, y: 1.05),
                           startRadius: 10, endRadius: 520)
        }
        .ignoresSafeArea()
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases, id: \.self) { item in
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        tab = item
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .font(.system(size: 19, weight: .semibold))
                        Text(item.rawValue)
                            .font(.caption2.bold())
                    }
                    .foregroundStyle(tab == item ? green : .white.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background {
                        if tab == item {
                            Capsule().fill(.black.opacity(0.42))
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .glassSurface(radius: 34, interactive: true)
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }

    private func pageScroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                content()
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 108)
        }
    }

    private func glassCircleButton(_ icon: String, tint: Color = .white,
                                   action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .glassSurface(radius: 22, interactive: true)
    }

    // MARK: - 车辆页

    private var vehiclePage: some View {
        pageScroll {
            HStack {
                glassCircleButton("steeringwheel") { showSettings = true }
                Spacer()
                VStack(spacing: 2) {
                    Text("我的领克 03")
                        .font(.headline)
                    Text(isDemo
                         ? (credentials.isLoggedIn ? "演示数据 · 还差签名密钥" : "演示数据 · 登录后显示真实车况")
                         : "车况更新于 \(status.updatedAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? "--")")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
                glassCircleButton(isRefreshing ? "arrow.triangle.2.circlepath" : "arrow.clockwise",
                                  tint: green) { Task { await refresh() } }
            }

            heroSection

            if heroMode == .model3D && !carModelFailed {
                paintTrimRow
            }

            HStack(spacing: 10) {
                statusChip(status.doorsLocked == true ? "已锁车" : "未锁车",
                           dot: status.doorsLocked == true ? green : .red)
                statusChip(status.parkingBrakeOn == true ? "已驻车" : "未驻车",
                           dot: status.parkingBrakeOn == true ? green : .red)
                heroToggle
            }

            HStack(spacing: 12) {
                rangeCard
                tempCard
            }

            controlRow

            HStack(alignment: .top, spacing: 12) {
                tireCard
                warmCabinCard
            }

            sentryRow
            mapCard
        }
    }

    private var heroSection: some View {
        ZStack {
            if heroMode == .model3D {
                if carModelFailed {
                    // 车模加载失败回退程序化车模，并显示具体错误便于定位
                    ZStack(alignment: .bottom) {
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
                    VStack(spacing: 4) {
                        Text(carModelError.isEmpty ? "车模加载失败" : carModelError)
                            .font(.caption2).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(.black.opacity(0.55), in: Capsule())
                        Button("重试车模") {
                            carModelFailed = false; carModelReady = false
                            carModelProgress = 0; carModelAttempt += 1
                        }.font(.caption.bold()).foregroundStyle(green)
                    }.padding(.bottom, 6)
                    }
                } else {
                    ZStack {
                        CarModelWebView(paint: $carPaint, trim: $carTrim,
                                        onProgress: { carModelProgress = $0 },
                                        onReady: { carModelReady = true },
                                        onFailure: { msg in carModelError = msg; carModelFailed = true })
                            .id(carModelAttempt)
                        if !carModelReady {
                            VStack(spacing: 8) {
                                ProgressView(value: carModelProgress)
                                    .tint(green)
                                    .frame(width: 150)
                                Text("车模加载中 \(Int(carModelProgress * 100))% · 首次约 2.8 MB")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                        }
                    }
                }
            } else {
                photoHero
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.4), radius: 20, y: 10)
            }
        }
        .frame(height: 238)
    }

    private var paintTrimRow: some View {
        HStack(spacing: 10) {
            Text("2023 款 03").font(.caption.bold()).lineLimit(1)
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassSurface(radius: 18, interactive: true)
            Spacer()
            Text(carPaint.name)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
            HStack(spacing: 7) {
                ForEach(CarPaint.all) { paint in
                    Button { carPaint = paint } label: {
                        Circle()
                            .fill(paint.color)
                            .frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(
                                paint == carPaint ? green : .white.opacity(0.35),
                                lineWidth: paint == carPaint ? 2.5 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .glassSurface(radius: 18, interactive: true)
        }
    }

    private static let heroImage: UIImage? = {
        guard let data = Data(base64Encoded: HeroImageData.base64) else { return nil }
        return UIImage(data: data)
    }()

    private var photoHero: some View {
        GeometryReader { geo in
            if let uiImage = Self.heroImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width + 28, height: geo.size.height + 18)
                    .offset(x: -14 + motion.tilt.width, y: -9 + motion.tilt.height)
                    .clipped()
            } else {
                Color.black.opacity(0.25)
            }
        }
    }

    private var heroToggle: some View {
        HStack(spacing: 2) {
            ForEach(HeroMode.allCases, id: \.self) { mode in
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        heroMode = mode
                    }
                } label: {
                    Text(mode.rawValue)
                        .font(.caption.bold())
                        .foregroundStyle(heroMode == mode ? .black : .white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background {
                            if heroMode == mode {
                                Capsule().fill(.white.opacity(0.92))
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .glassSurface(radius: 18, interactive: true)
    }

    private func statusChip(_ title: String, dot: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 7, height: 7)
                .shadow(color: dot, radius: 4)
            Text(title).font(.caption.bold())
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .glassSurface(radius: 18)
    }

    private var rangeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("续航").font(.caption).foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text(status.fuelLiters.map { String(format: "油量 %.1f L", $0) } ?? "油量 --")
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(status.rangeKm.map(String.init) ?? "--")
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                Text("km").font(.subheadline).foregroundStyle(.white.opacity(0.7))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    Capsule().fill(green)
                        .frame(width: geo.size.width * CGFloat(min(max((status.fuelPercent ?? 0) / 100, 0), 1)))
                        .shadow(color: green.opacity(0.7), radius: 6)
                }
            }
            .frame(height: 6)
            Text("总里程 \(status.odometerKm.map(String.init) ?? "--") km")
                .font(.caption2).foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassSurface(radius: 26)
    }

    private var tempCard: some View {
        Button { showClimate = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("车内温度").font(.caption).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.bold())
                        .foregroundStyle(.white.opacity(0.5))
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(isDemo ? "21.5" : "--")
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                    Text("℃").font(.subheadline).foregroundStyle(.white.opacity(0.7))
                }
                Text(status.remoteClimateOn == true ? "远程空调开" : "远程空调关")
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
                Text("点按进入温控")
                    .font(.caption2).foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .buttonStyle(.plain)
        .glassSurface(radius: 26, interactive: true)
    }

    private var controlRow: some View {
        HStack(spacing: 4) {
            controlItem("车窗", "macwindow") { phase2("车窗控制") }
            VStack(spacing: 6) {
                Button { phase2("锁车") } label: {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 54, height: 54)
                        .background(Circle().fill(green))
                        .shadow(color: green.opacity(0.65), radius: 12)
                }
                .buttonStyle(.plain)
                Text("锁车").font(.caption)
            }
            .frame(maxWidth: .infinity)
            controlItem("解锁", "lock.open.fill") { phase2("解锁") }
            controlItem("尾门", "car.side.rear.open") { phase2("尾门控制") }
            controlItem("鸣笛", "megaphone.fill") { phase2("鸣笛") }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 8)
        .glassSurface(radius: 28)
    }

    private func controlItem(_ title: String, _ icon: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .semibold))
                    .frame(height: 54)
                Text(title).font(.caption)
            }
            .foregroundStyle(.white.opacity(0.92))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private var tireCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(status.tirePressureKpa.isEmpty ? "胎压" : "胎压 bar", systemImage: "circle.dashed")
                .font(.caption.bold())
                .foregroundStyle(.white.opacity(0.8))
            ZStack {
                carTopView
                VStack {
                    HStack {
                        tireValue(0, "左前")
                        Spacer()
                        tireValue(1, "右前")
                    }
                    Spacer()
                    HStack {
                        tireValue(2, "左后")
                        Spacer()
                        tireValue(3, "右后")
                    }
                }
            }
            .frame(height: 132)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassSurface(radius: 26)
    }

    private func tireValue(_ index: Int, _ label: String) -> some View {
        let kpa = status.tirePressureKpa.indices.contains(index) ? status.tirePressureKpa[index] : nil
        let warning = status.tireWarning.indices.contains(index) && status.tireWarning[index]
        // 真实接口只给胎压报警状态、没有数值，如实显示正常/报警，不编造 bar 值
        let text = kpa.map { String(format: "%.2f", Double($0) / 100) }
            ?? (status.tireWarning.indices.contains(index) ? (warning ? "报警" : "正常") : "--")
        return VStack(alignment: .leading, spacing: 1) {
            Text(text)
                .font(.system(.callout, design: .rounded).bold())
                .foregroundStyle(warning ? .red : .white)
            Text(label).font(.caption2).foregroundStyle(.white.opacity(0.6))
        }
    }

    private var carTopView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(.white.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(.white.opacity(0.22), lineWidth: 1)
                )
                .frame(width: 62, height: 128)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.white.opacity(0.16))
                .frame(width: 46, height: 44)
                .offset(y: -6)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.white.opacity(0.13))
                .frame(width: 48, height: 16)
                .offset(y: -46)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.white.opacity(0.13))
                .frame(width: 48, height: 14)
                .offset(y: 48)
        }
    }

    private var warmCabinCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("一键暖舱", systemImage: "thermometer.sun.fill")
                .font(.caption.bold())
                .foregroundStyle(.white.opacity(0.8))
            Toggle("", isOn: $warmCabin)
                .labelsHidden()
                .tint(green)
                .onChange(of: warmCabin) { _, on in
                    if on { phase2("一键暖舱"); warmCabin = false }
                }
            Text("主驾座椅加热 · 空调 26℃")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
            Divider().overlay(.white.opacity(0.15))
            HStack {
                Text("预约出行").font(.caption)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.bold())
                    .foregroundStyle(.white.opacity(0.5))
            }
            .onTapGesture { phase2("预约出行") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassSurface(radius: 26)
    }

    private var sentryRow: some View {
        HStack {
            Label("驻车监控", systemImage: "shield.lefthalf.filled")
                .font(.subheadline.bold())
            Spacer()
            Toggle("", isOn: $sentryMode)
                .labelsHidden()
                .tint(green)
                .onChange(of: sentryMode) { _, on in
                    if on { phase2("驻车监控"); sentryMode = false }
                }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .glassSurface(radius: 24)
    }

    private var carCoordinate: CLLocationCoordinate2D {
        if let lat = status.latitude, let lon = status.longitude {
            return Self.gcjCoordinate(latitude: lat, longitude: lon)
        }
        return CLLocationCoordinate2D(latitude: 30.657, longitude: 104.065)
    }

    private var mapCard: some View {
        VStack(spacing: 0) {
            Map(position: .constant(.region(MKCoordinateRegion(
                center: carCoordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012))))) {
                Annotation("领克 03", coordinate: carCoordinate) {
                    ZStack {
                        Circle().fill(green).frame(width: 34, height: 34)
                            .shadow(color: green.opacity(0.8), radius: 10)
                        Image(systemName: "car.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .frame(height: 190)
            .allowsHitTesting(false)
            HStack(spacing: 10) {
                Image(systemName: "location.north.fill")
                    .foregroundStyle(green)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(.white.opacity(0.12)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("车辆位置").font(.caption2).foregroundStyle(.white.opacity(0.6))
                    Text(status.address ?? "--")
                        .font(.subheadline.bold())
                        .lineLimit(1)
                }
                Spacer()
                if let mins = status.parkedMinutes {
                    Text("停 \(mins / 60)h \(mins % 60)m")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .padding(14)
        }
        .glassSurface(radius: 28)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    // MARK: - 行程页

    private struct DayKm: Identifiable {
        let id = UUID()
        let day: String
        let km: Double
    }

    private var weekData: [DayKm] {
        [DayKm(day: "8日", km: 0), DayKm(day: "9日", km: 24), DayKm(day: "10日", km: 12),
         DayKm(day: "11日", km: 20), DayKm(day: "12日", km: 0), DayKm(day: "13日", km: 67),
         DayKm(day: "14日", km: 18)]
    }

    private var tripsPage: some View {
        pageScroll {
            pageTitle("行程")
            HStack(spacing: 12) {
                kpiCard("累计里程", status.odometerKm.map { "\($0)" } ?? "--", "km")
                kpiCard("今日里程", status.todayKm.map { String(format: "%.0f", $0) } ?? "--", "km")
                kpiCard("小计里程", status.tripMeter1Km.map { String(format: "%.0f", $0) } ?? "--", "km")
            }
            mileageChartCard
            calendarCard
            tripListCard
        }
    }

    private func pageTitle(_ title: String) -> some View {
        Text(title)
            .font(.title3.bold())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
    }

    private func kpiCard(_ title: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.7))
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(unit).font(.caption2).foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassSurface(radius: 24)
    }

    private var mileageChartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("里程统计").font(.caption).foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text(isDemo ? "演示" : "实时")
                    .font(.caption2.bold())
                    .foregroundStyle(green)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(green.opacity(0.18)))
            }
            HStack(spacing: 8) {
                Text("近7天")
                    .font(.caption.bold())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Capsule().fill(green))
                Text("本月")
                    .font(.caption.bold())
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Capsule().fill(.white.opacity(0.14)))
                Spacer()
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("141").font(.system(size: 32, weight: .bold, design: .rounded))
                Text("km").font(.caption).foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text("近7天合计 · 5 天有行程")
                    .font(.caption2).foregroundStyle(.white.opacity(0.6))
            }
            Chart(weekData) { item in
                AreaMark(x: .value("日", item.day), y: .value("km", item.km))
                    .foregroundStyle(LinearGradient(colors: [green.opacity(0.35), green.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value("日", item.day), y: .value("km", item.km))
                    .foregroundStyle(green)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                    .interpolationMethod(.catmullRom)
                PointMark(x: .value("日", item.day), y: .value("km", item.km))
                    .foregroundStyle(green)
                    .symbolSize(36)
                    .annotation(position: .top) {
                        Text("\(Int(item.km))")
                            .font(.caption2.bold())
                            .foregroundStyle(.white.opacity(0.85))
                    }
            }
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel().foregroundStyle(.white.opacity(0.65))
                }
            }
            .frame(height: 150)
        }
        .padding(16)
        .glassSurface(radius: 26)
    }

    private var calendarCard: some View {
        let days: [(Int, Int?)] = [(1, 24), (2, 12), (3, 20), (4, nil), (5, 67), (6, 18),
                                    (7, 9), (8, nil), (9, 24), (10, 12), (11, 20), (12, nil),
                                    (13, 67), (14, 18)]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("行程日历", systemImage: "calendar").font(.subheadline.bold())
                Spacer()
                Text("12月 141 km").font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            Text("2026年12月")
                .font(.caption.bold())
                .frame(maxWidth: .infinity)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(days, id: \.0) { day, km in
                    VStack(spacing: 1) {
                        Text("\(day)").font(.caption2).foregroundStyle(.white.opacity(0.75))
                        Text(km.map(String.init) ?? "—")
                            .font(.caption.bold())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(day == 14 ? green : (km == nil ? .white.opacity(0.06) : green.opacity(0.28)))
                    )
                    .foregroundStyle(day == 14 ? .black : .white)
                }
            }
        }
        .padding(16)
        .glassSurface(radius: 26)
    }

    private var tripListCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近行程").font(.subheadline.bold())
                Spacer()
                Text(isDemo ? "演示数据" : "").font(.caption2).foregroundStyle(.white.opacity(0.55))
            }
            tripRow(km: "18.6", time: "08:12 - 08:47", detail: "耗时 35 分钟 · 平均车速 31.9 km/h")
            Divider().overlay(.white.opacity(0.14))
            tripRow(km: "42.3", time: "昨日 19:05 - 20:11", detail: "耗时 66 分钟 · 平均车速 38.5 km/h")
            Divider().overlay(.white.opacity(0.14))
            tripRow(km: "9.8", time: "昨日 12:20 - 12:41", detail: "耗时 21 分钟 · 平均车速 28.0 km/h")
        }
        .padding(16)
        .glassSurface(radius: 26)
    }

    private func tripRow(km: String, time: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                .foregroundStyle(green)
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.10)))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(km).font(.system(.title3, design: .rounded).bold())
                    Text("km").font(.caption).foregroundStyle(.white.opacity(0.65))
                }
                Text(detail).font(.caption2).foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Text(time).font(.caption2).foregroundStyle(.white.opacity(0.65))
        }
    }

    // MARK: - 用油页

    private var fuelPage: some View {
        pageScroll {
            pageTitle("用油")
            fuelStatsCard
            consumptionCard
            weeklyConsumptionCard
            refuelCard
        }
    }

    private var fuelStatsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("用油统计", systemImage: "fuelpump.fill").font(.subheadline.bold())
                Spacer()
                Text(isDemo ? "演示" : "实时").font(.caption2).foregroundStyle(green)
            }
            HStack {
                statBlock("油量", status.fuelLiters.map { String(format: "%.1f L", $0) } ?? "--")
                statBlock("续航", status.rangeKm.map { "\($0) km" } ?? "--")
                statBlock("平均油耗", status.avgFuelConsumption.map { String(format: "%.1f L/100km", $0) } ?? "--")
            }
            Text(isDemo ? "演示数据，登录并填签名密钥后显示真实值。" : "油量/续航/平均油耗为车辆接口真实值。")
                .font(.caption2).foregroundStyle(.white.opacity(0.55))
        }
        .padding(16)
        .glassSurface(radius: 26)
    }

    private func statBlock(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption2).foregroundStyle(.white.opacity(0.6))
            Text(value).font(.system(.headline, design: .rounded).bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var consumptionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("本周油耗构成").font(.subheadline.bold())
                Spacer()
                Text("演示").font(.caption2).foregroundStyle(green)
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("11.2").font(.system(size: 32, weight: .bold, design: .rounded))
                Text("L").font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            GeometryReader { geo in
                HStack(spacing: 2) {
                    Capsule().fill(green).frame(width: geo.size.width * 0.86)
                    Capsule().fill(Color.blue).frame(width: geo.size.width * 0.09)
                    Capsule().fill(.white.opacity(0.35))
                }
            }
            .frame(height: 9)
            legendRow(color: green, name: "行车", percent: "86.0%", value: "9.6 L")
            legendRow(color: .blue, name: "空调", percent: "9.0%", value: "1.0 L")
            legendRow(color: .white.opacity(0.5), name: "其他", percent: "5.0%", value: "0.6 L")
        }
        .padding(16)
        .glassSurface(radius: 26)
    }

    private func legendRow(color: Color, name: String, percent: String, value: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(name).font(.caption)
            Spacer()
            Text(percent).font(.caption).foregroundStyle(.white.opacity(0.65))
            Text(value).font(.caption.bold()).frame(width: 56, alignment: .trailing)
        }
    }

    private var weeklyConsumptionCard: some View {
        let data: [DayKm] = [DayKm(day: "10月19日", km: 8.1), DayKm(day: "10月26日", km: 7.9),
                             DayKm(day: "11月2日", km: 7.6), DayKm(day: "11月9日", km: 7.7),
                             DayKm(day: "11月16日", km: 7.8)]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("近5周百公里油耗").font(.subheadline.bold())
                Spacer()
                Text("最近一周").font(.caption2).foregroundStyle(.white.opacity(0.6))
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("7.8").font(.system(size: 32, weight: .bold, design: .rounded))
                Text("L/100km").font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            Chart(data) { item in
                BarMark(x: .value("周", item.day), y: .value("油耗", item.km))
                    .foregroundStyle(item.day == "11月16日" ? green : .white.opacity(0.32))
                    .cornerRadius(6)
                    .annotation(position: .top) {
                        Text(String(format: "%.1f", item.km))
                            .font(.caption2.bold())
                            .foregroundStyle(.white.opacity(0.85))
                    }
            }
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel().foregroundStyle(.white.opacity(0.65))
                }
            }
            .frame(height: 150)
        }
        .padding(16)
        .glassSurface(radius: 26)
    }

    private var refuelCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("加油记录", systemImage: "fuelpump.circle.fill").font(.subheadline.bold())
                Spacer()
                Text("本月 ¥420").font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            refuelRow(date: "12月8日 18:24", detail: "38.6 L · 92号", amount: "¥312")
            Divider().overlay(.white.opacity(0.14))
            refuelRow(date: "11月21日 09:03", detail: "35.2 L · 92号", amount: "¥285")
            Divider().overlay(.white.opacity(0.14))
            refuelRow(date: "11月2日 20:41", detail: "41.0 L · 92号", amount: "¥332")
        }
        .padding(16)
        .glassSurface(radius: 26)
    }

    private func refuelRow(date: String, detail: String, amount: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(date).font(.subheadline.bold())
                Text(detail).font(.caption2).foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Text(amount).font(.system(.headline, design: .rounded).bold())
        }
    }

    // MARK: - 功能页

    private var functionsPage: some View {
        pageScroll {
            pageTitle("功能")
            accountCard
            remoteControlCard
            statusDetailCard
            serviceGrid
            vehicleInfoCard
            settingsEntryCard
            Text(isDemo ? "个人自用 · 凭据只存本机 · 当前为演示数据" : "个人自用 · 凭据只存本机 · 车辆页为真实车况")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.45))
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
        }
    }

    // 远程控车网格（动作码按小八车控清单预留，第二阶段接通）
    private var remoteControlCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("远程控车", systemImage: "key.radiowaves.forward.fill")
                    .font(.subheadline.bold())
                Spacer()
                Text(status.doorsLocked == true ? "已锁车" : "未锁车")
                    .font(.caption)
                    .foregroundStyle(status.doorsLocked == true ? green : .red)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4),
                      spacing: 16) {
                controlItem("锁车", "lock.fill") { phase2("锁车") }
                controlItem("解锁", "lock.open.fill") { phase2("解锁") }
                controlItem("远程启动", "power.circle.fill") { phase2("远程启动") }
                controlItem("熄火", "power") { phase2("熄火") }
                controlItem("空调", "thermometer.sun.fill") { showClimate = true }
                controlItem("车窗", "macwindow") { phase2("车窗控制") }
                controlItem("天窗", "sunroof.open") { phase2("天窗控制") }
                controlItem("后备箱", "car.side.rear.open") { phase2("后备箱控制") }
                controlItem("鸣笛", "megaphone.fill") { phase2("鸣笛寻车") }
                controlItem("闪灯", "lightbulb.fill") { phase2("闪灯寻车") }
                controlItem("座椅加热", "carseat.right.fill") { phase2("座椅加热") }
                controlItem("方向盘加热", "steeringwheel") { phase2("方向盘加热") }
                controlItem("遮阳帘", "blinds.horizontal.closed") { phase2("遮阳帘控制") }
                controlItem("通风", "wind") { phase2("座椅通风") }
                controlItem("除霜", "snowflake") { phase2("前挡除霜") }
                controlItem("哨兵", "shield.lefthalf.filled") { phase2("哨兵模式") }
            }
            Text("燃油 03 开远程空调需先启动发动机；控车在第二阶段接通。")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(16)
        .glassSurface(radius: 26)
    }

    // 车况详情：门窗/胎压数值/发动机（数据走现有真实/演示逻辑）
    private var statusDetailCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("车况详情").font(.subheadline.bold())
            infoRow("发动机", status.engineRunning == true ? "运行中" : "已熄火")
            infoRow("四门", doorWindowText(status.doorOpen, openWord: "开", closedWord: "关"))
            infoRow("四车窗", doorWindowText(status.windowOpen, openWord: "开", closedWord: "关"))
            infoRow("尾门 / 前盖 / 天窗",
                    "\(openText(status.trunkOpen)) / \(openText(status.hoodOpen)) / \(openText(status.sunroofOpen))")
            infoRow("胎压 kPa", tireKpaText)
            infoRow("平均油耗", status.avgFuelConsumption.map { String(format: "%.1f L/100km", $0) } ?? "--")
            infoRow("今日里程", status.todayKm.map { String(format: "%.1f km", $0) } ?? "--")
        }
        .padding(16)
        .glassSurface(radius: 26)
    }

    private func openText(_ value: Bool?) -> String {
        value == nil ? "--" : (value! ? "开" : "关")
    }

    private func doorWindowText(_ values: [Bool], openWord: String, closedWord: String) -> String {
        guard values.count == 4 else { return "--" }
        let labels = ["主驾", "副驾", "左后", "右后"]
        let open = zip(labels, values).filter { $0.1 }.map { $0.0 }
        return open.isEmpty ? "全部\(closedWord)" : open.joined(separator: "、") + openWord
    }

    private var tireKpaText: String {
        if status.tirePressureKpa.count == 4 {
            return status.tirePressureKpa.map(String.init).joined(separator: " / ")
        }
        if status.tireWarning.count == 4 {
            return status.tireWarning.contains(true) ? "有报警（接口无数值）" : "正常（接口无数值）"
        }
        return "--"
    }

    // 服务入口（小八功能矩阵：围栏/定时/轨迹/统计/小组件/数字钥匙）
    private var serviceGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                  spacing: 12) {
            functionTile("电子围栏", "location.circle.fill") { phase2("电子围栏") }
            functionTile("定时任务", "clock.badge.checkmark.fill") { phase2("定时任务") }
            functionTile("行程轨迹", "point.topleft.down.to.point.bottomright.curvepath") { tab = .trips }
            functionTile("油耗统计", "chart.bar.fill") { tab = .fuel }
            functionTile("车辆定位", "location.fill") { tab = .vehicle }
            functionTile("预约出行", "calendar.badge.clock") { phase2("预约出行") }
            functionTile("桌面小组件", "square.grid.2x2.fill") { showWidgetInfo = true }
            functionTile("数字钥匙", "key.fill") { phase2("蓝牙数字钥匙") }
            functionTile("健康诊断", "stethoscope") { phase2("健康诊断") }
            functionTile("刷新车况", "arrow.clockwise") { Task { await refresh() } }
        }
    }

    private var accountCard: some View {
        Button { showLogin = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(green)
                VStack(alignment: .leading, spacing: 3) {
                    Text(credentials.phone.isEmpty ? "未登录领克账号" : credentials.phone)
                        .font(.headline)
                    Text(credentials.isConfigured ? "已登录 · 真实车况已接通"
                         : credentials.isLoggedIn ? "已登录 · 还差签名密钥（设置页填）"
                         : "点按登录，凭据只存本机")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(16)
        }
        .buttonStyle(.plain)
        .glassSurface(radius: 26, interactive: true)
    }

    private func functionTile(_ title: String, _ icon: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(green)
                Text(title).font(.subheadline.bold())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        }
        .buttonStyle(.plain)
        .glassSurface(radius: 26, interactive: true)
    }

    private var vehicleInfoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("车辆信息").font(.subheadline.bold())
            infoRow("车型", "2023 款领克 03")
            infoRow("总里程", status.odometerKm.map { "\($0) km" } ?? "--")
            infoRow("12V 电压", status.batteryVoltage.map { String(format: "%.1f V", $0) } ?? "--")
            infoRow("保养剩余", status.maintenanceKmLeft.map { "\($0) km" } ?? "--")
            infoRow("水温", status.coolantTempC.map { "\($0) ℃" } ?? "--")
        }
        .padding(16)
        .glassSurface(radius: 26)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.65))
            Spacer()
            Text(value).font(.subheadline.bold())
        }
    }

    private var settingsEntryCard: some View {
        Button { showSettings = true } label: {
            HStack {
                Label("设置", systemImage: "gearshape.fill").font(.subheadline.bold())
                Spacer()
                Text("账号 · 签名参数").font(.caption).foregroundStyle(.white.opacity(0.6))
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(16)
        }
        .buttonStyle(.plain)
        .glassSurface(radius: 26, interactive: true)
    }
}

// MARK: - 小组件说明

struct WidgetInfoView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("桌面小组件", systemImage: "square.grid.2x2.fill")
                        .font(.title3.bold())
                    Text("计划提供三种小组件：续航油量、快捷控车（锁车/空调）、车辆位置。")
                    Text("小组件需要单独的 Widget Extension 目标和 App Group 共享车况数据，云端打包脚本也要跟着改，排在控车接通之后做。")
                    Text("在此之前，可以把本 App 放到主屏幕第一页，打开即自动刷新车况。")
                }
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .navigationTitle("小组件")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 车内温控

struct ClimateView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var targetTemp = 26
    @State private var climateOn = false
    @State private var message: String?
    private let green = Color(red: 0.13, green: 0.88, blue: 0.42)

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.98, green: 0.42, blue: 0.02),
                         Color(red: 0.55, green: 0.20, blue: 0.04),
                         Color(red: 0.12, green: 0.07, blue: 0.04)],
                startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16, weight: .bold))
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .glassSurface(radius: 22, interactive: true)
                        Spacer()
                        Text("车内温控").font(.headline)
                        Spacer()
                        Button {
                            climateOn.toggle()
                            message = climateOn ? "空调控制在第二阶段接通。" : nil
                        } label: {
                            Image(systemName: "power")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(climateOn ? green : .white)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .glassSurface(radius: 22, interactive: true)
                    }
                    Text("车内温度 21.5℃（演示）")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))

                    seatDiagram

                    HStack {
                        tempButton("minus") { targetTemp = max(16, targetTemp - 1) }
                        Spacer()
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text("\(targetTemp)")
                                .font(.system(size: 52, weight: .bold, design: .rounded))
                            Text("℃").foregroundStyle(.white.opacity(0.7))
                        }
                        Spacer()
                        tempButton("plus") { targetTemp = min(32, targetTemp + 1) }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
                    .glassSurface(radius: 28)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                        GridItem(.flexible(), spacing: 12),
                                        GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        climateTile("空调开启", "power")
                        climateTile("极速降温", "snowflake")
                        climateTile("极速升温", "flame.fill")
                        climateTile("快速除味", "wind")
                        climateTile("风挡除霜", "windshield.front.and.heat.waves")
                        climateTile("外循环", "arrow.triangle.2.circlepath")
                    }
                    if let message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                .padding(16)
            }
        }
        .foregroundStyle(.white)
    }

    private var seatDiagram: some View {
        HStack(spacing: 26) {
            seatIcon("主驾")
            seatIcon("副驾")
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .glassSurface(radius: 28)
    }

    private func seatIcon(_ label: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "carseat.right.fill")
                .font(.system(size: 64))
                .foregroundStyle(.white.opacity(0.88))
            HStack(spacing: 10) {
                Image(systemName: "heat.waves")
                Image(systemName: "fan.fill")
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.7))
            Text(label).font(.caption.bold())
        }
    }

    private func tempButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .bold))
                .frame(width: 52, height: 52)
        }
        .buttonStyle(.plain)
        .background(Circle().fill(.white.opacity(0.14)))
        .overlay(Circle().strokeBorder(.white.opacity(0.2)))
    }

    private func climateTile(_ title: String, _ icon: String) -> some View {
        Button {
            message = "\(title) 在第二阶段接通。"
        } label: {
            VStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 23, weight: .semibold))
                Text(title).font(.caption.bold())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        }
        .buttonStyle(.plain)
        .glassSurface(radius: 24, interactive: true)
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
    @State private var isError = false
    @State private var busy = false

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
                        Button("获取验证码") { Task { await sendCode() } }
                            .disabled(busy || phone.count < 11)
                    }
                }
                Section {
                    Button(busy ? "处理中…" : "登录") { Task { await doLogin() } }
                        .frame(maxWidth: .infinity)
                        .disabled(busy || phone.count < 11 || code.isEmpty)
                } footer: {
                    Text("注意：领克账号是单会话，在这里登录会顶掉官方 App 的登录状态，官方 App 需要重新登录。验证码和凭据只在本机使用，不要发给任何人。")
                }
                if let message {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(isError ? .orange : .green)
                    }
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

    @MainActor
    private func sendCode() async {
        busy = true
        defer { busy = false }
        let client = LynkAPIClient(credentials: credentials)
        do {
            try await client.sendSMSCode(phone: phone)
            isError = false
            message = "验证码已发送，查收短信后填进来登录。"
        } catch {
            isError = true
            message = "发送失败：\(error.localizedDescription)\n可以先去官方领克 App 登录页获取验证码，再回来填到这里登录。"
        }
    }

    @MainActor
    private func doLogin() async {
        busy = true
        defer { busy = false }
        let client = LynkAPIClient(credentials: credentials)
        client.onCredentialsChanged = { credentials = $0 }
        do {
            let note = try await client.login(phone: phone, code: code)
            credentials = client.credentials
            isError = false
            message = note
        } catch {
            credentials = client.credentials
            isError = true
            message = error.localizedDescription
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Binding var credentials: LynkCredentials
    @Environment(\.dismiss) private var dismiss
    @State private var draft: LynkCredentials = .load()
    @State private var candidatesText: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("车辆接口签名密钥") {
                    SecureField("GRIC 签名密钥（32 位十六进制）", text: $draft.vehicleSignKey)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Text(draft.confirmedSignKey.isEmpty ? "还没填确认好的密钥。没有单把密钥时，用下面候选清单也行。" : "格式正确（32 位）。")
                        .font(.footnote)
                        .foregroundStyle(draft.confirmedSignKey.isEmpty ? .orange : .green)
                }
                Section("候选密钥清单（提取工具只给候选时用）") {
                    TextEditor(text: $candidatesText)
                        .frame(minHeight: 90)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    let count = LynkCredentials.extractSignKeyCandidates(from: candidatesText).count
                    Text(count > 0
                         ? "已识别 \(count) 个候选。保存后回车辆页刷新，App 会逐个试，命中的自动保存、其余自动清除。"
                         : "把 gric_candidates.json 的内容整段粘贴进来即可，不用自己挑。")
                        .font(.footnote)
                        .foregroundStyle(count > 0 ? .green : .secondary)
                }
                Section("账号状态") {
                    LabeledContent("手机号", value: draft.phone.isEmpty ? "未登录" : draft.phone)
                    LabeledContent("车牌", value: draft.plate.isEmpty ? "—" : draft.plate)
                    LabeledContent("登录状态", value: draft.isLoggedIn ? "已登录" : "未登录")
                }
                Section("高级（一般不用改）") {
                    TextField("手机号", text: $draft.phone).keyboardType(.phonePad)
                    TextField("deviceId", text: $draft.deviceId)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    SecureField("refreshToken", text: $draft.refreshToken)
                }
                Section {
                    Button("保存到钥匙串") {
                        draft.vehicleSignKey = draft.vehicleSignKey
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        draft.vehicleSignKeyCandidates =
                            LynkCredentials.extractSignKeyCandidates(from: candidatesText)
                        credentials = draft
                        draft.save()
                        dismiss()
                    }
                    Button("清除全部凭据", role: .destructive) {
                        LynkCredentials.clear()
                        credentials = LynkCredentials()
                        draft = LynkCredentials()
                        candidatesText = ""
                    }
                } footer: {
                    Text("全部只存本机钥匙串，不上传。签名密钥自行提取后填在这里，不要发到聊天或群里。")
                }
            }
            .navigationTitle("设置")
            .onAppear {
                if candidatesText.isEmpty {
                    candidatesText = draft.vehicleSignKeyCandidates.joined(separator: "\n")
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
