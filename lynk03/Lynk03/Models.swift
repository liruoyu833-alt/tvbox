import Foundation

/// 车况数据模型。字段对应国内领克只读车况集成已确认的实体语义；
/// 原始 JSON 字段名除 tripMeter1/2 外未公开，接通接口时在 LynkAPIClient 里做映射。
struct VehicleStatus: Equatable {
    var fuelPercent: Double?          // 剩余油量 %
    var rangeKm: Int?                 // 续航 km
    var odometerKm: Int?              // 总里程 km
    var tripMeter1Km: Double?         // 小计里程1 km（原始值 ×0.1）
    var tripMeter2Km: Double?         // 小计里程2 km（原始值 ×0.1）
    var coolantTempC: Int?            // 水温 ℃
    var speedKmh: Int?                // 车速 km/h
    var engineRunning: Bool?          // 发动机运行
    var batteryVoltage: Double?       // 12V 电压
    var maintenanceKmLeft: Int?       // 保养剩余里程
    var maintenanceDaysLeft: Int?     // 保养剩余天数
    var todayKm: Double?              // 今日里程
    var address: String?              // 停车位置地址
    var parkedMinutes: Int?           // 停车时长（分钟）
    var latitude: Double?
    var longitude: Double?
    var doorsLocked: Bool?            // 中控锁
    var doorOpen: [Bool] = []         // 四门
    var windowOpen: [Bool] = []       // 四车窗
    var trunkOpen: Bool?
    var hoodOpen: Bool?
    var sunroofOpen: Bool?
    var parkingBrakeOn: Bool?         // 电子手刹
    var tirePressureKpa: [Int] = []   // 四轮胎压 kPa
    var tireWarning: [Bool] = []      // 四轮胎压报警
    var remoteClimateOn: Bool?        // 远程空调状态
    var updatedAt: Date?

    static let demo = VehicleStatus(
        fuelPercent: 62, rangeKm: 438, odometerKm: 28654,
        tripMeter1Km: 312.4, tripMeter2Km: 1280.7,
        coolantTempC: 24, speedKmh: 0, engineRunning: false,
        batteryVoltage: 12.6, maintenanceKmLeft: 7346, maintenanceDaysLeft: 182,
        todayKm: 18.6, address: "演示数据 · 接口接通后显示真实停车位置",
        parkedMinutes: 95, latitude: nil, longitude: nil,
        doorsLocked: true, doorOpen: [false, false, false, false],
        windowOpen: [false, false, false, false],
        trunkOpen: false, hoodOpen: false, sunroofOpen: false,
        parkingBrakeOn: true,
        tirePressureKpa: [238, 240, 236, 239],
        tireWarning: [false, false, false, false],
        remoteClimateOn: false, updatedAt: Date()
    )
}

/// 登录与签名参数。全部只存本机钥匙串，不上传、不进聊天。
struct LynkCredentials: Codable, Equatable {
    var phone: String = ""
    var deviceId: String = ""
    var refreshToken: String = ""        // bearer<uuid>，约 28-30 天，轮换后写回
    var accessToken: String = ""
    var loginKeyId: String = ""          // 登录密钥 ID（数字串）
    var loginKey: String = ""            // 登录密钥
    var vehicleSignKey: String = ""      // 车辆接口签名密钥（32 位十六进制）
    var appCode: String = ""             // 续期访问码（可选兜底）

    var isConfigured: Bool {
        !refreshToken.isEmpty && !deviceId.isEmpty
    }
}
