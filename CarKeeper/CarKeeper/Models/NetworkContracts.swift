import Foundation

// MARK: - Real wire contract (ground truth: changan_net_log_20260922.log)
//
// This file is the single documented reference for the actual JSON shapes
// returned by m.iov.changan.com.cn / scrm.changan.com.cn, captured from a
// real device trace. It intentionally does NOT replace the dynamic
// `[String: Any]` + `ci*` pipeline used throughout Services/Models/Features
// (API.swift, ApiModels.swift, ViewModels.swift): that pipeline already
// tolerates the real-world quirks visible in the log - mixed key casing
// ("carName" vs the call sites' "CarName"), a field whose type changes
// between responses (the envelope's "code" arrives as the JSON string "2"
// on a token-expired reply and as the JSON number 0 on success), and lookup
// through more than one wrapper shape. Replacing that pipeline with strict
// `Decodable` structs would make the app *less* tolerant of exactly the kind
// of drift the log demonstrates actually happens on this backend.
//
// Instead, these are typed, read-only "views" over the same dictionaries the
// app already produces, built from the same proven `ci*` accessors
// (ApiModels.swift). They give every important endpoint a compile-time
// checked, documented field list matching the real payloads below.
//
// Round 2 update: `VM` (ViewModels.swift) decodes every cache-backed
// read through these types in place of per-call-site `ciString`/`ciNumber`
// string-key lookups, while every VM function keeps its original parameter
// and return types so no caller anywhere in Features/AppStore changes. The
// raw dictionaries themselves are still what `AppStore.caches` stores and
// what the raw-dump debug views (`RawDataSection`, `DevView`,
// `MessageProbeSection`) read directly - those intentionally need the full,
// untyped payload (including the 100+ fields this file does not model), so
// the cache storage itself was deliberately left as dictionaries rather than
// replaced with these structs. See REFACTOR_SUMMARY.md round 2 section for
// the full rationale and the file-by-file diff.
//
// B6 update (2026-12-15): every init now takes a `FlexObject` (the typed,
// case-insensitive, string/number tolerant container in Models/FlexObject.swift)
// instead of a raw dictionary - tolerance is unchanged, the shape is typed.
//
// Every struct below is deliberately a *subset* of the real payload: only
// the fields this app actually reads (cross-referenced against
// ViewModels.swift / Analysis.swift / AppDomain.swift) plus a handful of
// obviously-identifying fields seen in the log. The real payloads (notably
// `getControlStatus`) carry dozens of additional vendor/telemetry fields
// (e.g. `containerName`, `tuid`, `protocolVer`, `sidAndMid`) that nothing in
// this app consumes; they are intentionally left undocumented here rather
// than mirrored for their own sake.

enum CAEndpoint {
    // m.iov.changan.com.cn, all POST + Bearer token + "?...&token=..." query auth
    // (see APIClient.authenticated). Evidence: REQ lines in the log for each path.
    static let userInfo = "/appserver/api/user/getUserInfoByToken"
    static let myCars = "/appserver/api/car/getMyCars"
    static let chargeInfo = "/appserver/api/charge/info"
    static let carPm25 = "/appserver/api/car/pm/getCarPm25ByCarId"
    static let carLocation = "/appserver/api/cardata/getCarLocation"
    static let carCheck = "/appserver/api/carcheck/getCheckResult"
    static let messages = "/appserver/api/information/pageReceiverInfoByTime"
    // Not under /appserver - confirmed by the log's literal REQ URL.
    static let controlStatus = "/api/car/getControlStatus"
    static let controlInfo = "/api/car/getControlInfo"
    static let control = "/api/car/control"

    // scrm.changan.com.cn, APIConfig.authURL-relative.
    static let authPicSend = "/picSend"
    static let authSmsSend = "/smsSend"
    static let authAppLogin = "/appLogin"
    static let authRefresh = "/refresh"
}

// MARK: - /appserver/api/user/getUserInfoByToken

/// Matches the real `data` object, e.g.:
/// `{"userId":"39717783-...","openId":"842f277d...","userNickname":"139****0310",
///   "userFullname":"杨相美","mobile":"13986240310","gender":"f",
///   "birthday":"1990-02-28","status":"1","realnameAuthed":true, ...}`
struct CAUserInfo {
    let userId: String?
    let openId: String?
    let mobile: String?
    let userNickname: String?
    let userFullname: String?
    let gender: String?
    let birthday: String?
    let status: String?
    let source: String?
    let lastLoginTime: String?
    let registerTime: String?
    let realnameAuthed: Bool?

    init?(_ o: FlexObject) {
        guard !o.isEmpty else { return nil }
        userId = o.string("userId")
        openId = o.string("openId")
        mobile = o.string("mobile")
        userNickname = o.string("userNickname")
        userFullname = o.string("userFullname")
        gender = o.string("gender")
        birthday = o.string("birthday")
        status = o.string("status")
        source = o.string("source")
        lastLoginTime = o.string("lastLoginTime")
        registerTime = o.string("registerTime")
        realnameAuthed = o.bool("realnameAuthed")
    }
}

// MARK: - /appserver/api/car/getMyCars (one array element)

/// Matches a real element of `data`, e.g.:
/// `{"carId":"d2007f1c-...","vin":"LS6A3E039MB369588","carName":"电车",
///   "seriesCode":"A301-E-6","modelCode":"SC7001ABDBEV","plateNumber":"鄂AD76230",
///   "pin":"exist","isNev":1,"isCaCar":true,"funCode":"{...nested JSON string...}", ...}`
struct CACar {
    let carId: String?
    let vin: String?
    let carName: String?
    let carNameForCar: String?
    let seriesCode: String?
    let modelCode: String?
    let confCode: String?
    let confName: String?
    let engineNo: String?
    let plateNumber: String?
    let pin: String?
    let isNev: Int?
    let isCaCar: Bool?
    let insuranceCompany: String?
    let insurancePhone: String?
    let insuranceEndDate: String?
    let tserviceStatus: String?
    let tserviceEndtime: String?
    let realnameAuthStatus: String?
    let maintainSpaceMileage: Double?
    let lastMaintainMileage: Double?
    let currentDeviceType: String?
    /// Read by `VM.vehicleSummary` for the vehicle-info card; not shown in
    /// the captured `getMyCars` sample but present in the schema `VM` already
    /// queried for before this pass (`ciPick(c, ["Color"])`).
    let color: String?
    /// Round 6 addition (requirement B gap): whether the owner has enabled
    /// drive-history privacy on this car. Seen as `1` in the real
    /// `getMyCars` sample; previously decoded nowhere. Surfaced on the new
    /// "全车参数" tab (`VehicleTelemetryView`).
    let isPrivacyDrvingHistory: Int?
    /// Raw JSON-encoded feature-flag tree, e.g. `{"toolkit/newService":{"#openFW":1,...},...}`.
    /// Decoded on demand by `CarFeatures(funCode:)` in AppDomain.swift - kept as the
    /// raw string here rather than re-parsed, to avoid duplicating that logic.
    let funCode: String?

    init?(_ o: FlexObject) {
        guard !o.isEmpty else { return nil }
        carId = o.string("carId")
        vin = o.string("vin")
        carName = o.string("carName")
        carNameForCar = o.string("carNameForCar")
        seriesCode = o.string("seriesCode")
        modelCode = o.string("modelCode")
        confCode = o.string("confCode")
        confName = o.string("confName")
        engineNo = o.string("engineNo")
        plateNumber = o.string("plateNumber")
        pin = o.string("pin")
        isNev = o.int("isNev")
        isCaCar = o.bool("isCaCar")
        insuranceCompany = o.string("insuranceCompany")
        insurancePhone = o.string("insurancePhone")
        insuranceEndDate = o.string("insuranceEndDate")
        tserviceStatus = o.string("tserviceStatus")
        tserviceEndtime = o.string("tserviceEndtime")
        realnameAuthStatus = o.string("realnameAuthStatus")
        maintainSpaceMileage = o.number("maintainSpaceMileage")
        lastMaintainMileage = o.number("lastMaintainMileage")
        currentDeviceType = o.string("currentDeviceType")
        color = o.string("color")
        isPrivacyDrvingHistory = o.int("isPrivacyDrvingHistory")
        funCode = o.string("funCode")
    }
}

// MARK: - /appserver/api/charge/info

/// Matches the real `data` object, e.g.:
/// `{"chrgStatus":"3","remainPower":66.0,"chargeReservationStatus":0,
///   "chargeStarttime":"2024-05-19 23:34:00","chargeStoptime":"2024-05-20 07:59:00",
///   "remainedPowerMile":204,"powerLineStatus":0,"chargDeltMins":286, ...}`
struct CAChargeInfo {
    /// "1" charging, "2" nearly full, "3" not charging (see `ChargingState` in AppDomain.swift).
    let chrgStatus: String?
    let remainPower: Double?
    let chargeReservationStatus: Int?
    let chargeStarttime: String?
    let chargeStoptime: String?
    let remainedPowerMile: Double?
    let powerLineStatus: Int?
    let batteryChargeStatus: Int?
    let chargDeltMins: Int?
    let batteryHeatingStatus: Int?
    /// Round 8 addition (information-completeness audit): real field in the
    /// log (`"reservationBatteryHeatingStatus":0`), distinct in meaning
    /// from `batteryHeatingStatus` (current heating state) and
    /// `chargeReservationStatus` (reservation *to charge*) - this is
    /// specifically whether a scheduled *battery pre-heat* is armed.
    /// Modeled but never surfaced anywhere before this pass.
    let reservationBatteryHeatingStatus: Int?
    let reservationUseVehicleTime: String?
    /// Not in the original log sample for this endpoint, but read by
    /// `VM.chargePowerKW` under either spelling - some backend builds report
    /// instantaneous charge power directly instead of leaving the app to
    /// derive it from `totalVoltage * totalCurrent` (see `CAControlStatus`).
    let chargPower: Double?

    init?(_ o: FlexObject) {
        guard !o.isEmpty else { return nil }
        chrgStatus = o.string("chrgStatus")
        remainPower = o.number("remainPower")
        chargeReservationStatus = o.int("chargeReservationStatus")
        chargeStarttime = o.string("chargeStarttime")
        chargeStoptime = o.string("chargeStoptime")
        // Double, not Int: VM formats this with `.rounded()` (see
        // `VM.energy`), so truncating here first would silently change the
        // displayed value for any fractional reading.
        remainedPowerMile = o.number("remainedPowerMile")
        powerLineStatus = o.int("powerLineStatus")
        batteryChargeStatus = o.int("batteryChargeStatus")
        chargDeltMins = o.int("chargDeltMins")
        batteryHeatingStatus = o.int("batteryHeatingStatus")
        reservationBatteryHeatingStatus = o.int("reservationBatteryHeatingStatus")
        reservationUseVehicleTime = o.string("reservationUseVehicleTime")
        chargPower = o.number("chargPower", "chargingPower")
    }
}

// MARK: - /appserver/api/cardata/getCarLocation
// (also reused for the nested `carLocationResp` inside getCarPm25ByCarId)

/// Matches the real `data` object, e.g.:
/// `{"carId":"d2007f1c-...","lng":114.2323...,"lat":30.52225...,"speed":0.0,
///   "heading":550.4,"addrDesc":"汉阳区泰康同济(武汉)医院","gpsTime":"2026-09-22 07:19:28",
///   "status":2,"validGps":true}`
/// Note `heading` is observed outside 0-359 (550.4) in the real trace - callers
/// must normalize it (see `VM.norm360`), it is intentionally not pre-normalized here.
struct CACarLocation {
    let carId: String?
    let lng: Double?
    let lat: Double?
    let speed: Double?
    let heading: Double?
    let addrDesc: String?
    let gpsTime: String?
    let status: Int?
    let validGps: Bool?
    /// Snapshot image for the parked-car map card (`VM.locStatus`); the
    /// backend has been observed to populate either name for the same image.
    let locationImgUrl: String?
    let thumbnailLocationImgUrl: String?

    init?(_ o: FlexObject) {
        guard !o.isEmpty else { return nil }
        carId = o.string("carId")
        lng = o.number("lng")
        lat = o.number("lat")
        speed = o.number("speed")
        heading = o.number("heading")
        addrDesc = o.string("addrDesc")
        gpsTime = o.string("gpsTime")
        status = o.int("status")
        validGps = o.bool("validGps")
        locationImgUrl = o.string("locationImgurl")
        thumbnailLocationImgUrl = o.string("thumbnailLocationImgUrl")
    }
}

// MARK: - /appserver/api/car/pm/getCarPm25ByCarId

/// Matches the real `data` object, e.g.:
/// `{"pm25InnnerCarValue":"-1","carLocationResp":{...CACarLocation shape...},
///   "pm25OuterCarValue":"20.0","vehicleTemperature":0,"environmentalTemperature":0,
///   "updateTime":"2026-09-22 07:19:28.967"}`
/// Note the misspelling "Innner" (three n's) is in the real backend field name.
struct CACarPm25 {
    let pm25InnnerCarValue: String?
    let pm25OuterCarValue: String?
    let vehicleTemperature: Double?
    let environmentalTemperature: Double?
    let updateTime: String?
    let carLocationResp: CACarLocation?

    init?(_ o: FlexObject) {
        guard !o.isEmpty else { return nil }
        pm25InnnerCarValue = o.string("pm25InnnerCarValue")
        pm25OuterCarValue = o.string("pm25OuterCarValue")
        vehicleTemperature = o.number("vehicleTemperature")
        environmentalTemperature = o.number("environmentalTemperature")
        updateTime = o.string("updateTime")
        carLocationResp = o.object("carLocationResp").flatMap(CACarLocation.init)
    }
}

// MARK: - /api/car/getControlStatus
//
// This is the single largest real payload (100+ keys in the log). Only the
// subset this app actually consumes (ViewModels.swift / Analysis.swift) plus
// a few identifying fields is modeled - see the file header for why.

struct CADriveMotor {
    let num: Int?
    let state: String?
    let revolutionSpeed: Double?
    let torque: Double?
    let temperature: Double?
    let controllerTemperature: Double?
    let controllerInputVoltage: Double?
    let controllerDcBusCurrent: Double?

    init?(_ o: FlexObject) {
        guard !o.isEmpty else { return nil }
        num = o.int("num")
        state = o.string("state")
        revolutionSpeed = o.number("revolutionSpeed")
        torque = o.number("torque")
        temperature = o.number("temperature")
        controllerTemperature = o.number("controllerTemperature")
        controllerInputVoltage = o.number("controllerInputVoltage")
        controllerDcBusCurrent = o.number("controllerDcBusCurrent")
    }
}

struct CANevVoltageGroup {
    let childSystemNum: Int?
    let currentBatteryCount: Int?
    let batteryCount: Int?
    let chargeSystemVoltage: Double?
    let chargeSystemCurrent: Double?
    let batteryVoltage: [Double]

    init(_ o: FlexObject) {
        childSystemNum = o.int("childSystemNum")
        currentBatteryCount = o.int("currentBatteryCount")
        batteryCount = o.int("batteryCount")
        chargeSystemVoltage = o.number("chargeSystemVoltage")
        chargeSystemCurrent = o.number("chargeSystemCurrent")
        batteryVoltage = o.doubleArray("batteryVoltage")
    }
}

struct CANevTemperatureGroup {
    let childSystemNum: Int?
    let chargeTemperatureProbeNum: Int?
    let probeTemperatures: [Double]

    init(_ o: FlexObject) {
        childSystemNum = o.int("childSystemNum")
        chargeTemperatureProbeNum = o.int("chargeTemperatureProbeNum")
        probeTemperatures = o.doubleArray("probeTemperatures")
    }
}

struct CAAirState {
    let status: String?
    let temperature: String?
    let wind: String?

    init?(_ o: FlexObject) {
        guard !o.isEmpty else { return nil }
        status = o.string("status")
        temperature = o.string("temperature")
        wind = o.string("wind")
    }
}

struct CAControlStatus {
    // Identity / freshness
    let vin: String?
    let carId: String?
    let deviceTime: String?
    let lastUpdatedTime: String?
    let serverTime: String?
    let fireStatus: String?
    let carMode: Int?

    // Body
    let door: Double?
    let window: Double?
    let trunk: Double?
    let sunroof: Double?
    let driverDoorLock: Double?
    let brakeSystemAlarm: Double?
    let airbagSystemStatus: Double?

    // Drivetrain / odometer
    let shiftPosition: Double?
    let totalOdometer: Double?
    let driveMotorData: [CADriveMotor]

    // Battery pack
    let soc: Double?
    let remainedPowerMile: Double?
    let totalVoltage: Double?
    let totalCurrent: Double?
    let maxVoltageBattery: Double?
    let minVoltageBattery: Double?
    let maxVoltageBatteryNum: Int?
    let minVoltageBatteryNum: Int?
    let maxTemperatureValue: Double?
    let minTemperatureValue: Double?
    let insulateResistance: Double?
    let nevChargeSystemVoltageDtoList: [CANevVoltageGroup]
    let nevChargeSystemTemperatureDtoList: [CANevTemperatureGroup]

    // Fault codes
    let engineFaultCount: Double?
    let engineFaultCodes: String?
    let driveMotorFaultCount: Double?
    let driveMotorFaultCodes: String?
    let rechargeableStorageDevicesFaultCount: Double?
    let rechargeableStorageDevicesFaultCodes: String?
    let otherFaultCount: Double?
    let otherFaultCodes: String?

    // Alarm flags (0 = no alarm), surfaced together by `VM.activeAlarms`.
    let maxAlarmLevel: Double?
    let batteryAlarm: Double?
    let insulationAlarm: Double?
    let batteryConsistencyDifferenceAlarm: Double?
    let highVoltageInterlockStateAlarm: Double?
    let singleBatteryOverVoltageAlarm: Double?
    let singleBatteryUnderVoltageAlarm: Double?
    let socLowAlarm: Double?
    let socHighAlarm: Double?
    let socJumpAlarm: Double?
    let temperatureDifferenceAlarm: Double?
    let driveMotorTemperatureAlarm: Double?
    let driveMotorControllerTemperatureAlarm: Double?
    let vehicleStorageDeviceOvervoltageAlarm: Double?
    let vehicleStorageDeviceUndervoltageAlarm: Double?
    let rechargeableStorageDeviceMismatchAlarm: Double?
    let vehiclePureDeviceTypeOvercharge: Double?

    // Comfort / cabin
    let air: CAAirState?
    let driverSeatAirStatus: Double?
    let driverSeatHeatStatus: Double?
    let passengerSeatAirStatus: Double?
    let passengerSeatHeatStatus: Double?
    let airPurifierStatus: Double?

    // Tyres
    let lfTyrePressure: Double?
    let rfTyrePressure: Double?
    let lrTyrePressure: Double?
    let rrTyrePressure: Double?
    let leftFrontTireTemperature: Double?
    let rightFrontTireTemperature: Double?
    let leftRearTireTemperature: Double?
    let rightRearTireTemperature: Double?
    let lfPressureWarning: Double?
    let rfPressureWarning: Double?
    let lrPressureWarning: Double?
    let rrPressureWarning: Double?

    // GPS / telemetry
    let satNum: Int?
    let alti: Double?
    let lat: Double?
    let lng: Double?
    let validGps: Bool?

    // Round 6 additions (requirement B gap, see REFACTOR_SUMMARY.md round 6
    // section): real fields the backend returns in `getControlStatus` that
    // nothing in the app modeled before this pass. Surfaced on the new
    // "全车参数" tab (`VehicleTelemetryView`) and, for the two DC-DC alarms,
    // folded into `VM.activeAlarms` - those two were previously silently
    // dropped despite following the exact same "0 = 正常" alarm convention
    // every other `*Alarm` field in this struct already uses.
    /// Real-time vehicle speed reported by the control-status endpoint
    /// (distinct from `CACarLocation.speed`, which comes from GPS).
    let vehicleSpeed: Double?
    let dcStatus: Int?
    let dcdcStatusAlarm: Double?
    let dcdcTemperatureAlarm: Double?
    let keyAlarm: Double?
    let keyLowPower: Double?
    let powerBatteryStatus: Double?
    let batteryPowerSystemStatus: Double?
    let tireTemperatureStatus: Double?
    let accPedal: Double?
    let brakePedal: Double?
    let shiftPositionStatus: Double?
    /// Charge indicator lamp on the instrument cluster - folded into
    /// `ControlBody.BodyState.lampRows` alongside the existing lamps.
    let batteryChargeLightStatus: Double?
    /// Round 8 addition (information-completeness audit): real spec field
    /// (number of drive motors on this car) present in the log, never
    /// modeled or shown anywhere before this pass.
    let driveMotorNum: Int?

    init?(_ o: FlexObject) {
        guard !o.isEmpty else { return nil }

        vin = o.string("vin")
        carId = o.string("carId")
        deviceTime = o.string("deviceTime")
        lastUpdatedTime = o.string("lastUpdatedTime")
        serverTime = o.string("serverTime")
        fireStatus = o.string("fireStatus")
        carMode = o.int("carMode")

        door = o.number("door")
        window = o.number("window")
        trunk = o.number("trunk")
        sunroof = o.number("sunroof")
        driverDoorLock = o.number("driverDoorLock")
        brakeSystemAlarm = o.number("brakeSystemAlarm")
        airbagSystemStatus = o.number("airbagSystemStatus")

        shiftPosition = o.number("shiftPosition")
        totalOdometer = o.number("totalOdometer")
        let motorList = o.array("driveMotorData").isEmpty ? o.array("motorData") : o.array("driveMotorData")
        driveMotorData = motorList.compactMap(CADriveMotor.init)

        soc = o.number("soc")
        // Double, not Int: VM formats this with `.rounded()`, so truncating
        // here first would silently change the displayed value.
        remainedPowerMile = o.number("remainedPowerMile")
        totalVoltage = o.number("totalVoltage")
        totalCurrent = o.number("totalCurrent")
        maxVoltageBattery = o.number("maxVoltageBattery")
        minVoltageBattery = o.number("minVoltageBattery")
        maxVoltageBatteryNum = o.int("maxVoltageBatteryNum")
        minVoltageBatteryNum = o.int("minVoltageBatteryNum")
        maxTemperatureValue = o.number("maxTemperatureValue")
        minTemperatureValue = o.number("minTemperatureValue")
        insulateResistance = o.number("insulateResistance")
        nevChargeSystemVoltageDtoList = o.array("nevChargeSystemVoltageDtoList").map(CANevVoltageGroup.init)
        nevChargeSystemTemperatureDtoList = o.array("nevChargeSystemTemperatureDtoList").map(CANevTemperatureGroup.init)

        engineFaultCount = o.number("engineFaultCount")
        engineFaultCodes = o.string("engineFaultCodes")
        driveMotorFaultCount = o.number("driveMotorFaultCount")
        driveMotorFaultCodes = o.string("driveMotorFaultCodes")
        rechargeableStorageDevicesFaultCount = o.number("rechargeableStorageDevicesFaultCount")
        rechargeableStorageDevicesFaultCodes = o.string("rechargeableStorageDevicesFaultCodes")
        otherFaultCount = o.number("otherFaultCount")
        otherFaultCodes = o.string("otherFaultCodes")

        maxAlarmLevel = o.number("maxAlarmLevel")
        batteryAlarm = o.number("batteryAlarm")
        insulationAlarm = o.number("insulationAlarm")
        batteryConsistencyDifferenceAlarm = o.number("batteryConsistencyDifferenceAlarm")
        highVoltageInterlockStateAlarm = o.number("highVoltageInterlockStateAlarm")
        singleBatteryOverVoltageAlarm = o.number("singleBatteryOverVoltageAlarm")
        singleBatteryUnderVoltageAlarm = o.number("singleBatteryUnderVoltageAlarm")
        socLowAlarm = o.number("socLowAlarm")
        socHighAlarm = o.number("socHighAlarm")
        socJumpAlarm = o.number("socJumpAlarm")
        temperatureDifferenceAlarm = o.number("temperatureDifferenceAlarm")
        driveMotorTemperatureAlarm = o.number("driveMotorTemperatureAlarm")
        driveMotorControllerTemperatureAlarm = o.number("driveMotorControllerTemperatureAlarm")
        vehicleStorageDeviceOvervoltageAlarm = o.number("vehicleStorageDeviceOvervoltageAlarm")
        vehicleStorageDeviceUndervoltageAlarm = o.number("vehicleStorageDeviceUndervoltageAlarm")
        rechargeableStorageDeviceMismatchAlarm = o.number("rechargeableStorageDeviceMismatchAlarm")
        vehiclePureDeviceTypeOvercharge = o.number("vehiclePureDeviceTypeOvercharge")

        air = o.object("air").flatMap(CAAirState.init)
        driverSeatAirStatus = o.number("driverSeatAirStatus")
        driverSeatHeatStatus = o.number("driverSeatHeatStatus")
        passengerSeatAirStatus = o.number("passengerSeatAirStatus")
        passengerSeatHeatStatus = o.number("passengerSeatHeatStatus")
        airPurifierStatus = o.number("airPurifierStatus")

        lfTyrePressure = o.number("lfTyrePressure")
        rfTyrePressure = o.number("rfTyrePressure")
        lrTyrePressure = o.number("lrTyrePressure")
        rrTyrePressure = o.number("rrTyrePressure")
        leftFrontTireTemperature = o.number("leftFrontTireTemperature")
        rightFrontTireTemperature = o.number("rightFrontTireTemperature")
        leftRearTireTemperature = o.number("leftRearTireTemperature")
        rightRearTireTemperature = o.number("rightRearTireTemperature")
        lfPressureWarning = o.number("lfPressureWarning")
        rfPressureWarning = o.number("rfPressureWarning")
        lrPressureWarning = o.number("lrPressureWarning")
        rrPressureWarning = o.number("rrPressureWarning")

        satNum = o.int("satNum")
        alti = o.number("alti")
        lat = o.number("lat")
        lng = o.number("lng")
        validGps = o.bool("validGps")

        // Round 6 additions - see property declarations above for context.
        vehicleSpeed = o.number("vehicleSpeed")
        dcStatus = o.int("dcStatus")
        dcdcStatusAlarm = o.number("dcdcStatusAlarm")
        dcdcTemperatureAlarm = o.number("dcdcTemperatureAlarm")
        keyAlarm = o.number("keyAlarm")
        keyLowPower = o.number("keyLowPower")
        powerBatteryStatus = o.number("powerBatteryStatus")
        batteryPowerSystemStatus = o.number("batteryPowerSystemStatus")
        tireTemperatureStatus = o.number("tireTemperatureStatus")
        accPedal = o.number("accPedal")
        brakePedal = o.number("brakePedal")
        shiftPositionStatus = o.number("shiftPositionStatus")
        batteryChargeLightStatus = o.number("batteryChargeLightStatus")
        driveMotorNum = o.int("driveMotorNum")
    }
}

// MARK: - /appserver/api/carcheck/getCheckResult

/// Matches the real `data` object: a score + a recursive `details`/`child`
/// tree, e.g. `{"status":"normal","score":100,"normalCount":5,"riskCount":0,
///   "faultCount":0,"details":[{"itemName":"电器系统","itemCode":"electricSystem",
///   "child":[{"itemName":"安全气囊系统状态","itemCode":"airbagSystemStatus",
///   "status":"normal","detectValue":"0", ...}]}, ...]}`
struct CACheckDetail {
    let itemName: String?
    let itemCode: String?
    let status: String?
    let description: String?
    let detectValue: String?
    let suggest: String?
    let child: [CACheckDetail]

    init(_ o: FlexObject) {
        itemName = o.string("itemName")
        itemCode = o.string("itemCode")
        status = o.string("status")
        description = o.string("description")
        detectValue = o.string("detectValue")
        suggest = o.string("suggest")
        child = o.array("child").map(CACheckDetail.init)
    }
}

struct CACheckResult {
    let checkHistoryId: String?
    let carId: String?
    let status: String?
    let score: Double?
    let normalCount: Int?
    let riskCount: Int?
    let faultCount: Int?
    let checkTime: String?
    let carDataUpdateTime: String?
    let details: [CACheckDetail]

    init?(_ o: FlexObject) {
        guard !o.isEmpty else { return nil }
        checkHistoryId = o.string("checkHistoryId")
        carId = o.string("carId")
        status = o.string("status")
        score = o.number("score")
        normalCount = o.int("normalCount")
        riskCount = o.int("riskCount")
        faultCount = o.int("faultCount")
        checkTime = o.string("checkTime")
        carDataUpdateTime = o.string("carDataUpdateTime")
        details = o.array("details").map(CACheckDetail.init)
    }
}

// MARK: - /appserver/api/information/pageReceiverInfoByTime
//
// Evidence: the real response wraps a Spring-style `Page` object -
// `{"data":{"number":0,"last":false,"numberOfElements":56,"size":2000,
//   "totalPages":3,"content":[{...row...}, ...]}}` - already consumed by
// `APIClient.messageHasMore` / `messagesPages` for pagination (unchanged by
// this file). `CAMessageRow` documents one row of `content`.

struct CAMessageRow {
    let id: String?
    let stubId: String?
    let infoTypeId: String?
    let title: String?
    let content: String?
    let createdAt: String?
    let readStatus: Int?
    let realReceiverId: String?
    /// JSON-encoded string, e.g. `{"action":"INNER_JUMP","uri":"...",
    /// "uriParams":{"lat":...,"lng":...,"gpsTime":...}}` - parsed by `JumpParam.params`.
    let jumpParam: String?

    init?(_ o: FlexObject) {
        guard !o.isEmpty else { return nil }
        id = o.string("id")
        stubId = o.string("stubId")
        infoTypeId = o.string("infoTypeId")
        title = o.string("title")
        content = o.string("content")
        createdAt = o.string("createdAt")
        readStatus = o.int("readStatus")
        realReceiverId = o.string("realReceiverId")
        jumpParam = o.string("jumpParam")
    }
}

// MARK: - scrm.changan.com.cn/app-m/prod-api/auth/cac/refresh
//
// Evidence (both captures in the log, 09:56 and 17:05, are byte-identical in
// shape): `{"code":200,"data":{"status_code":0,"access_token":"...",
//   "refresh_token":"...","expires_in":86400,"userInfo":{...},"userInfoVo":{...}}}`.
// `APIClient.refreshOnce()` already extracts exactly the fields it needs via
// `ciString`/`ciNumber` and is intentionally left untouched by this pass
// (it is the most failure-sensitive path in the app - a parsing mistake here
// would hard-lock every signed-in user out). This struct exists purely as
// the documented contract for anyone extending the refresh flow later.
struct CATokenRefreshResult {
    let statusCode: Int?
    let accessToken: String?
    let refreshToken: String?
    let expiresIn: Double?

    init?(_ o: FlexObject) {
        guard !o.isEmpty else { return nil }
        statusCode = o.int("status_code", "statusCode")
        accessToken = o.string("access_token", "accessToken")
        refreshToken = o.string("refresh_token", "refreshToken")
        expiresIn = o.number("expires_in", "expiresIn")
    }
}
