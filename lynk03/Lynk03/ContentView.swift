import SwiftUI

struct ContentView: View {
    @State private var status: VehicleStatus = .demo
    @State private var isDemo = true
    @State private var credentials: LynkCredentials = .load()
    @State private var showSettings = false
    @State private var showLogin = false
    @State private var alertMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    headerCard
                    if isDemo { demoBanner }
                    fuelCard
                    gridCards
                    tireCard
                    doorsCard
                    locationCard
                    controlCard
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("我的领克 03")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("登录") { showLogin = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 16) {
                        Button { Task { await refresh() } } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        Button { showSettings = true } label: {
                            Image(systemName: "gearshape")
                        }
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(credentials: $credentials)
            }
            .sheet(isPresented: $showLogin) {
                LoginView(credentials: $credentials)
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

    // MARK: - Cards

    private var headerCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("领克 03").font(.title2.bold())
                Text(status.engineRunning == true ? "发动机运行中" : "已熄火")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "car.side.fill")
                .font(.system(size: 44))
                .foregroundStyle(.orange)
        }
        .cardStyle()
    }

    private var demoBanner: some View {
        Label("演示数据 · 车况接口接通后自动显示真实数据", systemImage: "info.circle")
            .font(.footnote)
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
    }

    private var fuelCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("油量", systemImage: "fuelpump.fill").font(.headline)
                Spacer()
                Text(status.fuelPercent.map { "\(Int($0))%" } ?? "--")
                    .font(.title3.bold())
            }
            ProgressView(value: (status.fuelPercent ?? 0) / 100)
                .tint(.orange)
            HStack {
                Text("续航 \(status.rangeKm.map(String.init) ?? "--") km")
                Spacer()
                Text("总里程 \(status.odometerKm.map(String.init) ?? "--") km")
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
        .cardStyle()
    }

    private var gridCards: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            metric("今日里程", status.todayKm.map { String(format: "%.1f km", $0) } ?? "--", "road.lanes")
            metric("小计里程", status.tripMeter1Km.map { String(format: "%.1f km", $0) } ?? "--", "gauge.with.dots.needle.33percent")
            metric("12V 电压", status.batteryVoltage.map { String(format: "%.1f V", $0) } ?? "--", "battery.100percent")
            metric("保养剩余", status.maintenanceKmLeft.map { "\($0) km" } ?? "--", "wrench.and.screwdriver")
            metric("水温", status.coolantTempC.map { "\($0) ℃" } ?? "--", "thermometer.medium")
            metric("车速", status.speedKmh.map { "\($0) km/h" } ?? "--", "speedometer")
        }
    }

    private func metric(_ title: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private var tireCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("胎压", systemImage: "circle.dashed").font(.headline)
            HStack {
                ForEach(0..<4, id: \.self) { i in
                    VStack(spacing: 4) {
                        Text(["左前", "右前", "左后", "右后"][i])
                            .font(.caption).foregroundStyle(.secondary)
                        Text(status.tirePressureKpa.indices.contains(i)
                             ? "\(status.tirePressureKpa[i])" : "--")
                            .font(.headline)
                            .foregroundStyle(
                                status.tireWarning.indices.contains(i) && status.tireWarning[i]
                                ? .red : .primary)
                        Text("kPa").font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .cardStyle()
    }

    private var doorsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("门锁车窗", systemImage: "lock.fill").font(.headline)
                Spacer()
                Text(status.doorsLocked == true ? "已锁车" : "未锁车")
                    .font(.subheadline.bold())
                    .foregroundStyle(status.doorsLocked == true ? .green : .red)
            }
            HStack {
                stateChip("车门", open: status.doorOpen.contains(true))
                stateChip("车窗", open: status.windowOpen.contains(true))
                stateChip("后备箱", open: status.trunkOpen == true)
                stateChip("天窗", open: status.sunroofOpen == true)
            }
        }
        .cardStyle()
    }

    private func stateChip(_ title: String, open: Bool) -> some View {
        Text("\(title) \(open ? "开" : "关")")
            .font(.caption.bold())
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(open ? Color.red.opacity(0.15) : Color.green.opacity(0.15))
            .foregroundStyle(open ? .red : .green)
            .clipShape(Capsule())
    }

    private var locationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("停车位置", systemImage: "mappin.and.ellipse").font(.headline)
            Text(status.address ?? "--").font(.subheadline)
            if let mins = status.parkedMinutes {
                Text("已停 \(mins / 60) 小时 \(mins % 60) 分钟")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private var controlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("远程控制", systemImage: "key.fill").font(.headline)
            HStack(spacing: 12) {
                controlButton("锁车", "lock.fill")
                controlButton("解锁", "lock.open.fill")
                controlButton("启动", "power")
                controlButton("空调", "snowflake")
            }
            Text("第二阶段功能：只读车况跑通后再接控车指令。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .cardStyle()
    }

    private func controlButton(_ title: String, _ icon: String) -> some View {
        Button {
            alertMessage = "控车功能在第二阶段接通，先把只读车况跑通。"
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Color(.tertiarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .foregroundStyle(.secondary)
    }
}

extension View {
    func cardStyle() -> some View {
        self
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16))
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
