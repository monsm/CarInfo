import Foundation

// MARK: - AN: battery / charge / power domains + the shared battery model
// Split out of Analysis.swift (round 2) - see that file's header note.
// `batteryDomain`/`chargeDomain`/`powerDomain` were `private static func`
// before the split; now `static func` (internal) so `AN.summarize` in
// Analysis.swift can still call them - see that file's header note for why
// this is not a behavior change.

extension AN {

    static func batteryDomain(_ cache: [String: Any?]) -> DomainVerdict {
        let b = batteryModel(cache)
        var d = DomainVerdict(key: "battery", label: "电池", url: "/pages/battery/battery",
                              cls: NA, short: "--", title: "暂无数据", reasons: [], metrics: [])
        let socText = (b.hasCtrl && !b.charging.soc.isEmpty && b.charging.soc != "--")
            ? "\(b.charging.soc)%" : "--"
        d.metrics.append(Metric(k: "SOC", v: socText))
        if let dv = b.diffV { d.metrics.append(Metric(k: "压差", v: String(format: "%.3f", dv) + " V")) }
        if let dt = b.diffT { d.metrics.append(Metric(k: "温差", v: String(format: "%.1f", dt) + " ℃")) }
        if !b.hasCtrl { return d }
        d.cls = OK; d.short = "正常"; d.title = "电池状态正常"
        if !b.alarms.isEmpty {
            d.cls = BAD; d.short = "异常"
            d.title = "电池告警 \(b.alarms.count) 项"
            for a in b.alarms.prefix(3) { d.reasons.append(Reason(t: "\(a) 触发", cls: BAD)) }
        }
        let vf = b.faults.first { $0.name == "储能设备" }
        if let vf, vf.count > 0 {
            if d.cls != BAD { d.cls = BAD; d.short = "异常"; d.title = "储能设备故障码 \(vf.count) 条" }
            d.reasons.append(Reason(t: "储能故障码 \(vf.count) 条" + (vf.codes.isEmpty ? "" : "：" + vf.codes), cls: BAD))
        }
        if d.cls == OK, let dv = b.diffV, dv >= 0.05 {
            d.cls = WARN; d.short = "关注"; d.title = "单体一致性偏差"
            d.reasons.append(Reason(t: "压差 \(String(format: "%.3f", dv))V 偏高", cls: WARN))
        }
        if d.cls == OK, let dt = b.diffT, dt >= 8 {
            d.cls = WARN; d.short = "关注"; d.title = "电池温差偏大"
            d.reasons.append(Reason(t: "温差 \(String(format: "%.1f", dt))℃ 偏大", cls: WARN))
        }
        if d.cls == OK && d.reasons.isEmpty {
            d.reasons.append(Reason(t: "单体一致性正常，无告警", cls: OK))
        }
        if d.reasons.count > 3 { d.reasons.removeLast(d.reasons.count - 3) }
        return d
    }

    static func chargeDomain(_ cache: [String: Any?]) -> DomainVerdict {
        let b = batteryModel(cache)
        let c = b.charging
        var d = DomainVerdict(key: "charge", label: "充电", url: "/pages/battery/battery",
                              cls: OK, short: "未充电", title: "未充电", reasons: [], metrics: [])
        if !b.hasChg { d.cls = NA; d.short = "--"; d.title = "暂无充电数据"; return d }
        let isChg = c.text == "充电中" || c.text == "即将充满"
        d.short = isChg ? "充电中" : "未充电"
        d.title = isChg ? "充电中 \(c.power)" : "未充电"
        if !c.power.isEmpty && c.power != "--" { d.metrics.append(Metric(k: "功率", v: c.power)) }
        if !c.reserveTime.isEmpty && c.reserveTime != "--" { d.metrics.append(Metric(k: "预约用车", v: c.reserveTime)) }
        if c.powerLine == "异常" {
            d.cls = WARN; d.short = "关注"; d.title = "电源线路异常"
            d.reasons.append(Reason(t: "电源线路状态异常，充电可能中断", cls: WARN))
        } else if c.powerLine != "--" {
            d.reasons.append(Reason(t: "电源线路正常", cls: OK))
        }
        return d
    }

    static func powerDomain(_ cache: [String: Any?]) -> DomainVerdict {
        let b = batteryModel(cache)
        var d = DomainVerdict(key: "power", label: "动力", url: "/pages/battery/battery",
                              cls: NA, short: "--", title: "暂无数据", reasons: [], metrics: [])
        let mf = b.faults.first { $0.name == "驱动电机" }
        if let m = b.motors.first {
            if m.rpm != "--" { d.metrics.append(Metric(k: "转速", v: "\(m.rpm) rpm")) }
            if m.torque != "--" { d.metrics.append(Metric(k: "扭矩", v: "\(m.torque) N·m")) }
            let t1 = Double(m.temp.replacingOccurrences(of: "℃", with: "")) ?? -1
            let t2 = Double(m.ctrlTemp.replacingOccurrences(of: "℃", with: "")) ?? -1
            let tMax = max(t1, t2)
            d.cls = OK; d.short = "正常"; d.title = "电机系统正常"
            if tMax >= 75 {
                d.cls = WARN; d.short = "关注"; d.title = "电机温度偏高"
                d.reasons.append(Reason(t: "电机 / 控制器温度 \(Int(tMax))℃", cls: WARN))
            } else if tMax >= 0 {
                d.reasons.append(Reason(t: "电机温度正常（\(Int(tMax))℃）", cls: OK))
            }
        }
        if let mf, mf.count > 0 {
            d.cls = BAD; d.short = "异常"; d.title = "驱动电机故障码 \(mf.count) 条"
            d.reasons.append(Reason(t: "电机故障码 \(mf.count) 条" + (mf.codes.isEmpty ? "" : "：" + mf.codes), cls: BAD))
        }
        if d.cls == NA && mf == nil {
            return DomainVerdict(key: "never", label: "", url: "", cls: NA,
                                 short: "", title: "", reasons: [], metrics: [])
        }
        return d
    }
}

func batteryModel(_ cache: [String: Any?]) -> BatteryModel {
    let control = cacheObject(cache, "control")
    let charge = cacheObject(cache, "charge")
    let hasCtrl = control != nil
    let hasChg = charge != nil

    func collect(_ listKey: String, _ itemKey: String) -> [Double] {
        guard hasCtrl, let list = ciArray(control, [listKey]) else { return [] }
        var out: [Double] = []
        for sub in list {
            let arr: [Any] = ciPick(sub, [itemKey]) as? [Any] ?? []
            for v in arr {
                let d: Double?
                if let s = v as? String { d = Double(s) }
                else if let n = v as? NSNumber { d = n.doubleValue }
                else { d = nil }
                if let d { out.append(d) }
            }
        }
        return out
    }
    let cells = collect("NevChargeSystemVoltageDtoList", "BatteryVoltage")
    let probes = collect("NevChargeSystemTemperatureDtoList", "ProbeTemperatures")

    func statsOf(_ arr: [Double]) -> CellStats? {
        guard let s = AN.stats(arr) else { return nil }
        return CellStats(min: s.min, max: s.max, avg: s.avg, count: s.count, bars: AN.barsOf(arr))
    }
    let cellStats = statsOf(cells)
    let probeStats = statsOf(probes)

    let diffV: Double? = {
        guard let hi = ciNumber(control, ["MaxVoltageBattery"]),
              let lo = ciNumber(control, ["MinVoltageBattery"]) else { return nil }
        return abs(hi - lo)
    }()
    let diffT: Double? = {
        guard let hi = ciNumber(control, ["MaxTemperatureValue"]),
              let lo = ciNumber(control, ["MinTemperatureValue"]) else { return nil }
        return abs(hi - lo)
    }()

    let motors: [MotorModel] = {
        guard hasCtrl else { return [] }
        let list = (ciArray(control, ["DriveMotorData"])?.isEmpty == false ? ciArray(control, ["DriveMotorData"])
            : (ciArray(control, ["MotorData"])?.isEmpty == false ? ciArray(control, ["MotorData"]) : nil)) ?? []
        return list.map { m in
            MotorModel(
                num: VM.n0(ciPick(m, ["Num"])) ?? "--",
                state: VM.s(ciPick(m, ["State"])) ?? "--",
                rpm: VM.n0(ciPick(m, ["RevolutionSpeed"])) ?? "--",
                torque: VM.n0(ciPick(m, ["Torque"])) ?? "--",
                temp: VM.n0(ciPick(m, ["Temperature"])) ?? "--",
                ctrlTemp: VM.n0(ciPick(m, ["ControllerTemperature"])) ?? "--",
                inputV: VM.n1(ciPick(m, ["ControllerInputVoltage"])) ?? "--",
                dcBus: VM.n0(ciPick(m, ["ControllerDcBusCurrent"])) ?? "--"
            )
        }
    }()

    func fault(_ name: String, _ countKey: String, _ codeKey: String) -> FaultItem {
        let n = ciNumber(control, [countKey]) ?? 0
        let code = VM.s(ciPick(control, [codeKey])) ?? ""
        return FaultItem(name: name, count: Int(max(0, n)), codes: code.isEmpty || code == "无" ? "" : code)
    }
    let faults: [FaultItem] = [
        fault("发动机", "EngineFaultCount", "EngineFaultCodes"),
        fault("驱动电机", "DriveMotorFaultCount", "DriveMotorFaultCodes"),
        fault("储能设备", "RechargeableStorageDevicesFaultCount", "RechargeableStorageDevicesFaultCodes"),
        fault("其他", "OtherFaultCount", "OtherFaultCodes")
    ]

    let alarms: [String] = VM.activeAlarms(cache)

    let chgState = ChargingState(raw: VM.s(ciPick(charge, ["ChrgStatus"])))
    let chgText = chgState.text
    let chgCls = chgState.isCharging ? "ok" : ""

    let charging = ChargeDetail(
        text: chgText, cls: chgCls,
        soc: VM.n0(ciPick(charge, ["RemainPower"])) ?? "--",
        range: VM.n0(ciPick(charge, ["RemainedPowerMile"])) ?? VM.n0(ciPick(control, ["RemainedPowerMile"])) ?? "--",
        power: { let p = VM.chargePowerKW(charge, control); return p == nil ? "--" : "\(Int(p!)) kW" }(),
        durMin: VM.n0(ciPick(charge, ["ChargDeltMins"])) ?? "--",
        start: VM.s(ciPick(charge, ["ChargeStarttime"])) ?? "--",
        end: VM.s(ciPick(charge, ["ChargeStoptime"])) ?? "--",
        powerLine: AN.triState(ciNumber(charge, ["PowerLineStatus"]),
                               on: "正常", off: "异常"),
        heating: AN.triStateBool(ciNumber(charge, ["BatteryHeatingStatus"]),
                                 on: "开启", off: "关闭"),
        // Round 8 addition (information-completeness audit): real field,
        // modeled in NetworkContracts this round, never read anywhere before.
        heatReservation: AN.triStateBool(ciNumber(charge, ["ReservationBatteryHeatingStatus"]),
                                         on: "已预约", off: "未预约"),
        reservation: AN.triStateBool(ciNumber(charge, ["ChargeReservationStatus"]),
                                     on: "已预约", off: "未预约"),
        reserveTime: VM.s(ciPick(charge, ["ReservationUseVehicleTime"])) ?? "--"
    )

    let subsystems: [SubSystem] = (ciArray(control, ["NevChargeSystemVoltageDtoList"]) ?? []).map { sub in
        SubSystem(
            num: VM.n0(ciPick(sub, ["ChildSystemNum"])) ?? "--",
            count: VM.n0(ciPick(sub, ["CurrentBatteryCount"])) ?? VM.n0(ciPick(sub, ["BatteryCount"])) ?? "--",
            volt: VM.n1(ciPick(sub, ["ChargeSystemVoltage"])) ?? "--",
            amp: VM.n0(ciPick(sub, ["ChargeSystemCurrent"])) ?? "--",
            vMin: AN.extremeText(AN.numberList(sub, "BatteryVoltage"), digits: 3, lowest: true),
            vMax: AN.extremeText(AN.numberList(sub, "BatteryVoltage"), digits: 3, lowest: false)
        )
    }
    let tempSubs: [TempSub] = (ciArray(control, ["NevChargeSystemTemperatureDtoList"]) ?? []).map { sub in
        TempSub(
            num: VM.n0(ciPick(sub, ["ChildSystemNum"])) ?? "--",
            count: VM.n0(ciPick(sub, ["ChargeTemperatureProbeNum"])) ?? "--",
            tMin: AN.extremeText(AN.numberList(sub, "ProbeTemperatures"), digits: 1, lowest: true),
            tMax: AN.extremeText(AN.numberList(sub, "ProbeTemperatures"), digits: 1, lowest: false)
        )
    }

    return BatteryModel(
        hasCtrl: hasCtrl, hasChg: hasChg,
        cellStats: cellStats,
        cellMinNum: VM.n0(ciPick(control, ["MinVoltageBatteryNum"])),
        cellMaxNum: VM.n0(ciPick(control, ["MaxVoltageBatteryNum"])),
        probeStats: probeStats,
        diffV: diffV, diffT: diffT,
        subsystems: subsystems, tempSubs: tempSubs,
        motors: motors, faults: faults,
        faultTotal: faults.reduce(0) { $0 + $1.count },
        alarms: alarms, charging: charging
    )
}
