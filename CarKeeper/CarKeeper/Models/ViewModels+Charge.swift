import Foundation

// MARK: - VM: charge / energy domain
// Split out of ViewModels.swift (round 2) - see that file's header note.

extension VM {

    static func chargePowerKW(_ charge: [String: Any]?, _ control: [String: Any]?) -> Double? {
        let typedCharge = CAChargeInfo(FlexObject(charge))
        let typedControl = CAControlStatus(FlexObject(control))
        if let p = typedCharge?.chargPower, p > 0.1 { return p }
        guard let v = typedControl?.totalVoltage,
              let a = typedControl?.totalCurrent, a > 0 else { return nil }
        return v * a / 1000.0
    }

    static func energy(_ cache: [String: Any?], _ car: [String: Any]?) -> EnergyModel {
        let control = ciVal(cache, "control")
        let charge = ciVal(cache, "charge")
        let typedControl = CAControlStatus(FlexObject(control))
        let typedCharge = CAChargeInfo(FlexObject(charge))
        let hasCtrl = control != nil

        let socValue = typedCharge?.remainPower ?? typedControl?.soc
        let socKnown = socValue != nil
        let socPct = socValue.map { max(0, min(100, Int($0.rounded()))) } ?? 0
        let socStr = socKnown ? String(socPct) : "--"
        let chargeState = ChargingState(raw: typedCharge?.chrgStatus)
        let chargeText = chargeState.text
        let chargeCls = chargeState.cls

        let range = typedCharge?.remainedPowerMile.map { String(Int($0.rounded())) }
            ?? typedControl?.remainedPowerMile.map { String(Int($0.rounded())) }
            ?? "--"
        let volt = hasCtrl ? "\(n1(typedControl?.totalVoltage) ?? "--") V" : "--"
        let amp = hasCtrl ? "\(n1(typedControl?.totalCurrent) ?? "--") A" : "--"
        let btLo = n0(typedControl?.minTemperatureValue)
        let btHi = n0(typedControl?.maxTemperatureValue)
        let battTemp = (hasCtrl && btLo != nil && btHi != nil) ? "\(btLo!) ~ \(btHi!)℃" : "--"
        let insulate = hasCtrl ? "\(n0(typedControl?.insulateResistance) ?? "--") Ω" : "--"

        var charging: ChargingSession?
        if chargeState.isCharging {
            let pow = chargePowerKW(charge, control)
            charging = ChargingSession(
                start: typedCharge?.chargeStarttime.flatMap { $0.isEmpty ? nil : $0 } ?? "--",
                end: typedCharge?.chargeStoptime.flatMap { $0.isEmpty ? nil : $0 } ?? "--",
                durMin: typedCharge?.chargDeltMins.map { String($0) } ?? "--",
                power: pow == nil ? "--" : "\(Int(pow!)) kW"
            )
        }

        var online = OnlineState(text: "离线", cls: "bad")
        var updated = "--"
        if let uc = typedControl, uc.lastUpdatedTime != nil {
            if let age = VM.reportAge(uc) {
                updated = "车端 \(age.text)上报"
                online = OnlineState(text: "在线 · \(updated)", cls: age.stale ? "warn" : "ok")
            } else {
                let devT = uc.deviceTime ?? ""
                updated = devT.count > 10 ? devT : VM.nowText()
                online = OnlineState(text: "在线 · \(updated)", cls: "ok")
            }
        }

        let carName: String
        if let car {
            let typedCar = CACar(FlexObject(car))
            let cname = typedCar?.carName ?? ""
            let plate = typedCar?.plateNumber ?? ""
            carName = "\(cname) \(plate)".trimmingCharacters(in: .whitespaces)
        } else {
            carName = "未绑定车辆"
        }

        var timeToEmpty: String? = nil
        if let r = Double(range), r > 0, socPct > 0 {
            let hoursToEmpty = Int(r / 40.0)
            if hoursToEmpty > 0 {
                timeToEmpty = "约\(hoursToEmpty)小时"
            }
        }

        return EnergyModel(
            soc: socStr, socPct: socPct,
            // Round 23: was a standalone two-tier rule (ok/bad at a 15%
            // cutoff, no "warn" tier) that disagreed with the 20/40
            // three-tier rule `ChargeView`/`HomeModeHead` both already
            // used for the same SOC number under their own private
            // `socTint` - see `TokensPalette.socCls`'s doc comment for
            // the concrete mismatch this caused. `socWarn`'s own 15/30
            // trigger window (when to show the "电量较低" text at all)
            // is untouched - only which color class backs it changed.
            socCls: socKnown ? TokensPalette.socCls(socPct) : "na",
            socWarn: (socKnown && socPct < 30 && socPct >= 15) ? "电量偏低" : "",
            socKnown: socKnown,
            range: range, chargeText: chargeText, chargeCls: chargeCls,
            chargePct: socStr == "--" ? "--" : socStr,
            charging: charging, volt: volt, amp: amp, battTemp: battTemp, insulate: insulate,
            online: online, updated: updated, carName: carName,
            timeToEmpty: timeToEmpty
        )
    }
}
