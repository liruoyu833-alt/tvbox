import Foundation

/// 车况数据模型。字段语义按开源集成 hotkong/lynkco_cn（MIT）的
/// const.py SENSORS / BINARY_SENSORS 映射，见 LynkAPIClient.parseStatus。
struct VehicleStatus: Equatable {
    var fuelPercent: Double?          // 剩余油量 %（接口若提供 fuelLevelPct）
    var rangeKm: Int?                 // 续航 km（basic.distanceToEmpty）
    var odometerKm: Int?              // 总里程 km
    var tripMeter1Km: Double?         // 累计行程 km（tripMeter1 ×0.1）
    var tripMeter2Km: Double?         // 本次行程 km（tripMeter2 ×0.1）
    var coolantTempC: Int?            // 水温 ℃
    var speedKmh: Int?                // 车速 km/h
    var engineRunning: Bool?          // 发动机运行（engineStatus 0 = 运行）
    var batteryVoltage: Double?       // 12V 电压
    var maintenanceKmLeft: Int?       // 保养剩余里程
    var maintenanceDaysLeft: Int?     // 保养剩余天数
    var todayKm: Double?              // 今日里程（行程接口汇总）
    var address: String?              // 停车位置地址（逆地理编码）
    var parkedMinutes: Int?           // 停车时长（分钟）
    var latitude: Double?             // WGS-84
    var longitude: Double?
    var doorsLocked: Bool?            // 中控锁（centralLockingStatus != 0 = 已锁）
    var doorOpen: [Bool] = []         // 四门：主驾/副驾/左后/右后
    var windowOpen: [Bool] = []       // 四车窗
    var trunkOpen: Bool?
    var hoodOpen: Bool?
    var sunroofOpen: Bool?
    var parkingBrakeOn: Bool?         // 电子手刹
    var tirePressureKpa: [Int] = []   // 四轮胎压 kPa（真实接口只有报警状态时为空）
    var tireWarning: [Bool] = []      // 四轮胎压报警
    var remoteClimateOn: Bool?        // 远程空调状态
    var updatedAt: Date?              // 接口 updateTime
    var fuelLiters: Double?           // 剩余油量 L（runningStatus.fuelLevel）
    var avgFuelConsumption: Double?   // 平均油耗 L/100km
    var doorLocked: [Bool] = []       // 四门锁（doorLockStatus* 1 = 已锁）
    var trunkLocked: Bool?            // 后备箱锁（trunkLockStatus 0 = 已锁，极性相反）

    static let demo = VehicleStatus(
        fuelPercent: 62, rangeKm: 438, odometerKm: 28654,
        tripMeter1Km: 312.4, tripMeter2Km: 1280.7,
        coolantTempC: 24, speedKmh: 0, engineRunning: false,
        batteryVoltage: 12.6, maintenanceKmLeft: 7346, maintenanceDaysLeft: 182,
        todayKm: 18.6, address: "演示数据 · 登录并填签名密钥后显示真实停车位置",
        parkedMinutes: 95, latitude: nil, longitude: nil,
        doorsLocked: true, doorOpen: [false, false, false, false],
        windowOpen: [false, false, false, false],
        trunkOpen: false, hoodOpen: false, sunroofOpen: false,
        parkingBrakeOn: true,
        tirePressureKpa: [238, 240, 236, 239],
        tireWarning: [false, false, false, false],
        remoteClimateOn: false, updatedAt: Date(),
        fuelLiters: 31.6, avgFuelConsumption: 7.8,
        doorLocked: [true, true, true, true], trunkLocked: true
    )
}

/// 登录与签名参数。全部只存本机钥匙串，不上传、不进聊天。
struct LynkCredentials: Codable, Equatable {
    var phone: String = ""
    var deviceId: String = ""            // app_device_id，登录时生成
    var refreshToken: String = ""        // bearer<uuid>，约 30 天滑动续期
    var accessToken: String = ""         // app-services 会话 token（约 30 分钟）
    var accessTokenExpireAt: Double = 0  // 毫秒时间戳
    var refreshExpireAt: Double = 0
    var jwt: String = ""                 // gric 网关 JWT（7 天）
    var businessDeviceId: String = ""    // JWT claims 里的 deviceId
    var vin: String = ""
    var seriesCode: String = ""
    var plate: String = ""
    var vehicleIdentifier: String = ""   // base64(AES(VIN))
    var vehicleSeries: String = ""       // base64(seriesCode)
    var vehicleSignKey: String = ""      // GRIC 车辆接口签名密钥（32 位十六进制，用户填写）
    var vehicleSignKeyCandidates: [String] = []  // 未验证候选密钥（提取工具无 HAR 时产出，试签命中后清空）
    // 旧版字段，保留兼容已存钥匙串数据；登录密钥已内置，不再需要填写
    var loginKeyId: String = ""
    var loginKey: String = ""
    var appCode: String = ""

    var isLoggedIn: Bool { !refreshToken.isEmpty && !deviceId.isEmpty }
    /// 已确认的签名密钥（恰好 32 位十六进制），未确认时为空。
    var confirmedSignKey: String {
        let key = vehicleSignKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Self.isSignKey(key) ? key : ""
    }
    /// 试签顺序：已确认密钥在前，其后是未验证候选（去重、只留合法格式）。
    var signKeyCandidates: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in [vehicleSignKey] + vehicleSignKeyCandidates {
            let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if Self.isSignKey(key), seen.insert(key).inserted {
                result.append(key)
            }
        }
        return result
    }
    var hasSignKey: Bool { !signKeyCandidates.isEmpty }

    static func isSignKey(_ value: String) -> Bool {
        value.count == 32 && value.allSatisfy { $0.isHexDigit }
    }

    /// 从任意粘贴文本（候选清单 JSON / 多行列表）里提取所有恰好 32 位的
    /// 十六进制串。更长的十六进制串（如 64 位哈希）整段跳过，不截取子串。
    static func extractSignKeyCandidates(from text: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        var run = ""
        func flush() {
            if isSignKey(run), seen.insert(run).inserted {
                result.append(run)
            }
            run = ""
        }
        for character in text.lowercased() {
            if character.isHexDigit {
                run.append(character)
            } else {
                flush()
            }
        }
        flush()
        return result
    }
    /// 能拉真实车况：已登录 + 已填 GRIC 签名密钥
    var isConfigured: Bool { isLoggedIn && hasSignKey }

    enum CodingKeys: String, CodingKey {
        case phone, deviceId, refreshToken, accessToken, accessTokenExpireAt
        case refreshExpireAt, jwt, businessDeviceId, vin, seriesCode, plate
        case vehicleIdentifier, vehicleSeries, vehicleSignKey, vehicleSignKeyCandidates
        case loginKeyId, loginKey, appCode
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        phone = try c.decodeIfPresent(String.self, forKey: .phone) ?? ""
        deviceId = try c.decodeIfPresent(String.self, forKey: .deviceId) ?? ""
        refreshToken = try c.decodeIfPresent(String.self, forKey: .refreshToken) ?? ""
        accessToken = try c.decodeIfPresent(String.self, forKey: .accessToken) ?? ""
        accessTokenExpireAt = try c.decodeIfPresent(Double.self, forKey: .accessTokenExpireAt) ?? 0
        refreshExpireAt = try c.decodeIfPresent(Double.self, forKey: .refreshExpireAt) ?? 0
        jwt = try c.decodeIfPresent(String.self, forKey: .jwt) ?? ""
        businessDeviceId = try c.decodeIfPresent(String.self, forKey: .businessDeviceId) ?? ""
        vin = try c.decodeIfPresent(String.self, forKey: .vin) ?? ""
        seriesCode = try c.decodeIfPresent(String.self, forKey: .seriesCode) ?? ""
        plate = try c.decodeIfPresent(String.self, forKey: .plate) ?? ""
        vehicleIdentifier = try c.decodeIfPresent(String.self, forKey: .vehicleIdentifier) ?? ""
        vehicleSeries = try c.decodeIfPresent(String.self, forKey: .vehicleSeries) ?? ""
        vehicleSignKey = try c.decodeIfPresent(String.self, forKey: .vehicleSignKey) ?? ""
        vehicleSignKeyCandidates = try c.decodeIfPresent([String].self, forKey: .vehicleSignKeyCandidates) ?? []
        loginKeyId = try c.decodeIfPresent(String.self, forKey: .loginKeyId) ?? ""
        loginKey = try c.decodeIfPresent(String.self, forKey: .loginKey) ?? ""
        appCode = try c.decodeIfPresent(String.self, forKey: .appCode) ?? ""
    }
}
