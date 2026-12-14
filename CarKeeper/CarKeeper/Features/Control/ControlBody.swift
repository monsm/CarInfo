import Foundation

struct BodyState {
    struct Row: Identifiable, Equatable {
        var id: String { label }
        let label: String
        let value: String
        let cls: String
    }

    struct Lamp: Identifiable, Equatable {
        var id: String { label }
        let label: String
        let value: String
    }

    let summary: String
    let cls: String
    let doorRows: [Row]
    let windowRows: [Row]
    let extraRows: [Row]
    let lampRows: [Lamp]
    /// 四个门的锁字段是否至少有一个真实存在；没有锁数据时不能对外宣称
    /// 「四门已锁」（2026-12 审计 UI-4：门/窗/锁两套裁决）。
    let lockKnown: Bool
    let allLocked: Bool

    init?(control: [String: Any]?, windowsSupported: Bool = true) {
        guard let ctrl = control, !ctrl.isEmpty else { return nil }

        func num(_ k: String) -> Int? { ciNumberInt(ctrl, [k]) }

        var doorRows: [Row] = []
        var lockValues: [Int] = []
        let doorDefs: [(String, String, String)] = [
            ("左前门", "LeftFrontDoor", "LeftFrontDoorLock"),
            ("右前门", "RightFrontDoor", "RightFrontDoorLock"),
            ("左后门", "LeftRearDoor", "LeftRearDoorLock"),
            ("右后门", "RightRearDoor", "RightRearDoorLock")
        ]
        for (label, doorK, lockK) in doorDefs {
            let d = num(doorK), lk = num(lockK)
            if let lk { lockValues.append(lk) }
            if d == nil && lk == nil { continue }
            let parts: [String] = [
                d.map { $0 == 0 ? "已关" : "开启" },
                lk.map { $0 == 0 ? "已锁" : "未锁" }
            ].compactMap { $0 }
            if !parts.isEmpty {
                let isBad = (d != nil && d! != 0) || (lk != nil && lk! != 0)
                doorRows.append(Row(label: label, value: parts.joined(separator: " · "),
                                    cls: isBad ? "bad" : "ok"))
            }
        }

        var windowRows: [Row] = []
        let winDefs: [(String, String)] = [
            ("左前窗", "LeftAnteriorWindowDegree"),
            ("右前窗", "RightAnteriorWindowDegree"),
            ("左后窗", "LeftRearWindowDegree"),
            ("右后窗", "RightRearWindowDegree")
        ]
        for (label, degK) in winDefs {
            let deg = num(degK)
            if deg == nil { continue }
            let v = deg == 0 ? "关闭" : "开启 \(deg!)°"
            windowRows.append(Row(label: label, value: v, cls: deg != 0 ? "bad" : "ok"))
        }

        var lampRows: [Lamp] = []
        let lampDefs: [(String, String, String?)] = [
            ("近光灯", "LowBeam", nil),
            ("远光灯", "HighBeam", nil),
            ("前雾灯", "FrontFoglamp", "FrontFogLight"),
            ("后雾灯", "RearFoglamp", "RearFogLight"),
            ("示廓灯", "PositionLamp", "PositionLight"),
            ("左转向灯", "LeftTurnSignal", "TurnLndicatorLeft"),
            ("右转向灯", "RightTurnSignal", "TurnLndicatorRight"),
            // Round 6 addition (requirement B gap): real field, never shown
            // anywhere before this pass - fits naturally alongside the
            // other instrument-cluster lamps already rendered here.
            ("充电指示灯", "BatteryChargeLightStatus", nil)
        ]
        for (label, k1, k2) in lampDefs {
            let x1 = num(k1)
            var x2: Int? = nil
            if let k2 { x2 = num(k2) }
            if x1 == nil && x2 == nil { continue }
            let isOn = (x1.map { $0 != 0 } ?? false) || (x2.map { $0 != 0 } ?? false)
            lampRows.append(Lamp(label: label, value: isOn ? "亮" : "灭"))
        }

        var extraRows: [Row] = []
        if let hood = ciNumber(ctrl, ["Hood", "hood"]) {
            extraRows.append(Row(label: "引擎盖", value: hood == 0 ? "关闭" : "开启",
                                 cls: hood != 0 ? "bad" : "ok"))
        }
        if let sunroof = ciNumber(ctrl, ["Sunroof", "sunroof"]) {
            extraRows.append(Row(label: "天窗", value: sunroof == 0 ? "关闭" : "开启",
                                 cls: sunroof != 0 ? "bad" : "ok"))
        }
        // Round 7 arbitration: `trunk` is a real, already-modeled field
        // (CAControlStatus.trunk, confirmed present in real network capture
        // as `"trunk":0`) and the exact same field VM.bodyStatus already
        // surfaces elsewhere as "后备箱" - but this BodyState (the one that
        // actually drives the Control page's 3D car model and detail card)
        // never parsed it, so `trunkIsOpen()`'s `.contains("后备箱")` lookup
        // below always came up empty and the 3D model's trunk was always
        // rendered as "closed" regardless of its real state.
        if let trunk = ciNumber(ctrl, ["Trunk", "trunk"]) {
            extraRows.append(Row(label: "后备箱", value: trunk == 0 ? "已关" : "开启",
                                 cls: trunk != 0 ? "bad" : "ok"))
        }

        let windowBadCount = windowsSupported ? windowRows.filter { $0.cls == "bad" }.count : 0
        let badCount = doorRows.filter { $0.cls == "bad" }.count
            + windowBadCount
            + extraRows.filter { $0.cls == "bad" }.count

        self.doorRows = doorRows
        self.windowRows = windowRows
        self.extraRows = extraRows
        self.lampRows = lampRows
        self.lockKnown = !lockValues.isEmpty
        self.allLocked = !lockValues.isEmpty && lockValues.allSatisfy { $0 == 0 }
        let hasVisibleRows = !doorRows.isEmpty
            || (windowsSupported && !windowRows.isEmpty)
            || !lampRows.isEmpty
        self.summary = hasVisibleRows
            ? (badCount > 0 ? "\(badCount) 项异常" : "全部正常")
            : "--"
        self.cls = badCount > 0 ? "bad" : "ok"
    }
}
