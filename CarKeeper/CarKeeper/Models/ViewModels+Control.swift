import Foundation

// MARK: - VM: control-status domain (body / drive / comfort / tyres / alarms)
// Split out of ViewModels.swift (round 2) - see that file's header note.

extension VM {

    /// Zero external callers (verified with ripgrep across Services/Models/
    /// Features/Tests) - takes the typed struct directly rather than a raw
    /// dict, since nothing outside `energy()` (ViewModels+Charge.swift) calls it.
    static func reportAge(_ control: CAControlStatus?) -> (text: String, minutes: Int, stale: Bool)? {
        guard let d = VM.serverDate(control?.lastUpdatedTime)
                ?? VM.serverDate(control?.deviceTime) else { return nil }
        let mins = Int(Date().timeIntervalSince(d) / 60)
        guard mins >= 0 else { return nil }
        let text: String
        if mins < 2 { text = "刚刚" }
        else if mins < 60 { text = "\(mins) 分钟前" }
        else if mins < 60 * 24 { text = "\(mins / 60) 小时前" }
        else { text = "\(mins / (60 * 24)) 天前" }
        return (text, mins, mins >= 30)
    }

    static func activeAlarms(_ cache: [String: Any?]) -> [String] {
        guard let control = CAControlStatus(FlexObject(cacheObject(cache, "control"))) else { return [] }
        // Round 6 fix: these two real alarm bits follow the exact same
        // "0 = 正常" convention as every other flag in this list below, but
        // were never modeled before this pass (see NetworkContracts.swift)
        // and so were silently dropped - the car could be reporting a
        // DC-DC fault and nothing in the app would ever show it.
        let flags: [(label: String, value: Double?)] = [
            ("电池总报警", control.batteryAlarm), ("一致性差异", control.batteryConsistencyDifferenceAlarm),
            ("绝缘报警", control.insulationAlarm), ("高压互锁", control.highVoltageInterlockStateAlarm),
            ("单体过压", control.singleBatteryOverVoltageAlarm), ("单体欠压", control.singleBatteryUnderVoltageAlarm),
            ("SOC 过低", control.socLowAlarm), ("SOC 过高", control.socHighAlarm), ("SOC 跳变", control.socJumpAlarm),
            ("温差过大", control.temperatureDifferenceAlarm),
            ("电机过热", control.driveMotorTemperatureAlarm),
            ("控制器过热", control.driveMotorControllerTemperatureAlarm),
            ("储能过压", control.vehicleStorageDeviceOvervoltageAlarm),
            ("储能欠压", control.vehicleStorageDeviceUndervoltageAlarm),
            ("储能不匹配", control.rechargeableStorageDeviceMismatchAlarm),
            ("过充保护", control.vehiclePureDeviceTypeOvercharge),
            ("DC-DC 状态报警", control.dcdcStatusAlarm), ("DC-DC 温度报警", control.dcdcTemperatureAlarm)
        ]
        return flags.compactMap { f in
            guard let x = f.value, x != 0 else { return nil }
            return f.label
        }
    }

    static func bodyStatus(_ cache: [String: Any?]) -> [StatusChip] {
        let control = ciVal(cache, "control")
        let typedControl = CAControlStatus(FlexObject(control))
        let hasCtrl = control != nil

        func mk(_ label: String, _ ok: Bool?, _ text: String) -> StatusChip {
            StatusChip(
                label: label,
                ok: hasCtrl ? ok : nil,
                text: hasCtrl ? text : "--",
                cls: (!hasCtrl || ok == nil) ? "na" : (ok == true ? "ok" : "bad")
            )
        }

        func mkValue(_ label: String, _ val: Double?, _ yes: String, _ no: String) -> StatusChip {
            let ok: Bool? = val.map { $0 == 0 }
            return mk(label, ok, ok == nil ? "无数据" : (ok! ? yes : no))
        }

        var chips: [StatusChip] = []
        // 门/窗/锁以逐门字段为唯一裁决，聚合字段只做兜底；这样控制页的
        // 状态条与 3D 车身的四象限不会各说各话（2026-12 审计 UI-4）。
        func anyNonZero(_ keys: [String]) -> Bool? {
            let vals = keys.compactMap { ciNumberInt(control, [$0]) }
            return vals.isEmpty ? nil : vals.contains { $0 != 0 }
        }
        let doorsOpen = anyNonZero(["LeftFrontDoor", "RightFrontDoor",
                                    "LeftRearDoor", "RightRearDoor"])
            ?? typedControl?.door.map { $0 != 0 }
        let windowsOpen = anyNonZero(["LeftAnteriorWindowDegree", "RightAnteriorWindowDegree",
                                      "LeftRearWindowDegree", "RightRearWindowDegree"])
            ?? typedControl?.window.map { $0 != 0 }
        let unlocked = anyNonZero(["LeftFrontDoorLock", "RightFrontDoorLock",
                                   "LeftRearDoorLock", "RightRearDoorLock"])
            ?? typedControl?.driverDoorLock.map { $0 != 0 }
        chips.append(mk("车门", doorsOpen.map { !$0 },
                        doorsOpen == nil ? "无数据" : (doorsOpen! ? "开启" : "已关")))
        chips.append(mk("车窗", windowsOpen.map { !$0 },
                        windowsOpen == nil ? "无数据" : (windowsOpen! ? "开启" : "已关")))
        chips.append(mkValue("后备箱", typedControl?.trunk, "已关", "开启"))
        chips.append(mkValue("天窗", typedControl?.sunroof, "已关", "开启"))
        chips.append(mk("车锁", unlocked.map { !$0 },
                        unlocked == nil ? "无数据" : (unlocked! ? "未锁" : "已锁")))

        func guardChip(_ label: String, _ val: Double?) -> StatusChip {
            let good = val != nil && val == 0
            return mk(label, good, val == nil ? "--" : (good ? "正常" : "报警"))
        }
        chips.append(guardChip("制动", typedControl?.brakeSystemAlarm))
        chips.append(guardChip("气囊", typedControl?.airbagSystemStatus))
        return chips
    }

    static func driveStatus(_ cache: [String: Any?]) -> DriveModel {
        let control = ciVal(cache, "control")
        let typedControl = CAControlStatus(FlexObject(control))
        let hasCtrl = control != nil
        let location = ciVal(cache, "location")
        let typedLocation = CACarLocation(FlexObject(location))
        let speed = typedLocation?.speed

        let motor = typedControl?.driveMotorData.first

        let gearCls = (hasCtrl && (typedControl?.shiftPosition ?? 0) != 0) ? "bad" : ""

        var note = ""
        if hasCtrl {
            if let hi = typedControl?.maxVoltageBattery, let lo = typedControl?.minVoltageBattery {
                note += "单体压差 \(String(format: "%.3f", abs(hi - lo)))V"
            }
            if let ht = typedControl?.maxTemperatureValue, let lt = typedControl?.minTemperatureValue {
                note += (note.isEmpty ? "" : "  ·  ") + "温差 \(ht - lt)℃"
            }
        }

        let t = motor?.temperature
        let ct = motor?.controllerTemperature

        let fireSt = typedControl?.fireStatus ?? ""
        let fireCN: [String: String] = ["1": "启动", "2": "熄火"]
        let fireStatus = fireSt.isEmpty ? "" : (fireCN[fireSt] ?? fireSt)
        return DriveModel(
            speed: location != nil ? (n0(speed) ?? "--") : "--",
            mile: hasCtrl ? (n0(typedControl?.totalOdometer) ?? "--") : "--",
            gear: hasCtrl ? ((typedControl?.shiftPosition ?? 0) == 0 ? "P" : "D") : "--",
            gearSub: hasCtrl ? ((typedControl?.shiftPosition ?? 0) == 0 ? "驻车" : "行驶") : "",
            gearCls: gearCls,
            motorTemp: motor == nil ? "--" : "\(n0(t) ?? "--")℃ / \(n0(ct) ?? "--")℃",
            batteryNote: note,
            isMoving: location != nil && (speed ?? 0) > 0,
            fireStatus: fireStatus
        )
    }

    static func comfortStatus(_ cache: [String: Any?]) -> ComfortModel {
        let control = ciVal(cache, "control")
        let typedControl = CAControlStatus(FlexObject(control))
        let hasCtrl = control != nil
        let pmRaw = ciVal(cache, "pm25")
        let typedPm = CACarPm25(FlexObject(pmRaw))
        // Round 2 bug fix (log-verified): the real `getControlStatus` payload
        // nests this object under the lowercase key "air" (confirmed by
        // `changan_net_log_20260922.log`, e.g. `"air":{"temperature":"26",
        // "status":"0","wind":"3"}` - also already flagged, unfixed, in this
        // repo's own API-FIELD-MAP.md). The old code read it via
        // `nestedObject(control, "Air")`, a *case-sensitive* direct subscript
        // that could never match "air" - so `air` was always nil and the
        // Comfort card's AC status permanently showed "暂无数据" regardless of
        // the car's actual AC state. `CAControlStatus.air` decodes it through
        // `ciObject(dict, ["air"])`, which (like every other field in this
        // file) is case-insensitive, so this now resolves correctly.
        let air = typedControl?.air
        let acOnFinal: Bool? = air == nil ? nil : (air?.status != "0")

        let pmInRaw = typedPm?.pm25InnnerCarValue ?? ""
        let pmIn: String
        if pmInRaw == "-1" || pmInRaw.isEmpty { pmIn = "--" } else { pmIn = pmInRaw }
        let pmOut = typedPm?.pm25OuterCarValue ?? "--"

        let vehTemp = typedPm?.vehicleTemperature
        let envT = typedPm?.environmentalTemperature
        let purifier = typedControl?.airPurifierStatus

        // Round 38: seatD/seatP text already changes with real heat/vent
        // state (通风开/通风关 · 加热开/加热关), but ControlComfortSection's
        // detailRow never received a `cls` for these two rows, so they
        // rendered in flat secondary gray regardless of whether the seat
        // conditioning was actually on - the one row in that card that
        // didn't follow the "color echoes state" rule the AC row right
        // above it already uses. Mirrors acCls's na/off/ok three-way
        // split: no data -> na, data present but both off -> off
        // (still neutral gray, same as na, but a distinct state), either
        // one on -> ok (green).
        let seatDOn = (typedControl?.driverSeatAirStatus ?? 0) == 1
            || (typedControl?.driverSeatHeatStatus ?? 0) == 1
        let seatPOn = (typedControl?.passengerSeatAirStatus ?? 0) == 1
            || (typedControl?.passengerSeatHeatStatus ?? 0) == 1

        let acText = air == nil
            ? "暂无数据"
            : "\(acOnFinal == true ? "运行中" : "已关闭 · 上次设定") "
                + "\(air?.temperature ?? "26")℃ · 风量\(air?.wind ?? "0")档"
        let seatDText = hasCtrl
            ? "通风\((typedControl?.driverSeatAirStatus ?? 0) == 1 ? "开" : "关")"
                + " · 加热\((typedControl?.driverSeatHeatStatus ?? 0) == 1 ? "开" : "关")"
            : "--"
        let seatPText = hasCtrl
            ? "通风\((typedControl?.passengerSeatAirStatus ?? 0) == 1 ? "开" : "关")"
                + " · 加热\((typedControl?.passengerSeatHeatStatus ?? 0) == 1 ? "开" : "关")"
            : "--"
        return ComfortModel(
            acOn: acOnFinal,
            acText: acText,
            acCls: acOnFinal == nil ? "na" : (acOnFinal == true ? "ok" : "off"),
            seatD: seatDText,
            seatDCls: !hasCtrl ? "na" : (seatDOn ? "ok" : "off"),
            seatP: seatPText,
            seatPCls: !hasCtrl ? "na" : (seatPOn ? "ok" : "off"),
            pmIn: pmIn, pmOut: pmOut,
            cabinTemp: (vehTemp == nil || Int(vehTemp!) == 0) ? "--" : "\(Int(vehTemp!))℃",
            envTemp: (envT == nil || Int(envT!) == 0) ? "--" : "\(Int(envT!))℃",
            purifier: purifier == nil ? "--" : (purifier! == 1 ? "运行" : "关闭")
        )
    }

    static func tyreStatus(_ cache: [String: Any?]) -> TyreModel {
        let control = ciVal(cache, "control")
        let typedControl = CAControlStatus(FlexObject(control))
        let hasCtrl = control != nil

        func item(_ label: String, _ pres: Double?, _ temp: Double?, _ warnVal: Double?) -> TyreItem {
            let warn = (warnVal != nil && warnVal! > 0)
            return TyreItem(
                label: label,
                kpa: n0(pres) ?? "--",
                temp: n0(temp) ?? "--",
                cls: hasCtrl ? (warn ? "bad" : "ok") : "na",
                warn: warn
            )
        }
        let items = [
            item("左前", typedControl?.lfTyrePressure,
                 typedControl?.leftFrontTireTemperature,
                 typedControl?.lfPressureWarning),
            item("右前", typedControl?.rfTyrePressure,
                 typedControl?.rightFrontTireTemperature,
                 typedControl?.rfPressureWarning),
            item("左后", typedControl?.lrTyrePressure,
                 typedControl?.leftRearTireTemperature,
                 typedControl?.lrPressureWarning),
            item("右后", typedControl?.rrTyrePressure,
                 typedControl?.rightRearTireTemperature,
                 typedControl?.rrPressureWarning)
        ]
        let warnAny = items.contains { $0.warn }
        let temps: [Double] = [
            typedControl?.leftFrontTireTemperature, typedControl?.rightFrontTireTemperature,
            typedControl?.leftRearTireTemperature, typedControl?.rightRearTireTemperature
        ].compactMap { $0 }
        let tempRange: String
        if temps.isEmpty { tempRange = "--" }
        else if let tmin = temps.min(), let tmax = temps.max() { tempRange = "\(Int(tmin)) ~ \(Int(tmax))℃" }
        else { tempRange = "--" }

        return TyreModel(
            items: items,
            warnAny: warnAny,
            alarmText: hasCtrl ? (warnAny ? "胎压异常" : "胎压正常") : "--",
            alarmCls: hasCtrl ? (warnAny ? "bad" : "ok") : "na",
            tempRange: tempRange
        )
    }
}
