import Foundation

// MARK: - VM: vehicle health-check domain
// Split out of ViewModels.swift (round 2) - see that file's header note.

extension VM {

    static func healthModel(_ checkRaw: [String: Any]?) -> HealthModel? {
        guard let d = CACheckResult(FlexObject(checkRaw)) else { return nil }
        let score = d.score
        let map: [String: [String: String]] = [
            "normal": ["cls": "ok", "cn": "正常"], "ok": ["cls": "ok", "cn": "正常"],
            "fault": ["cls": "bad", "cn": "故障"], "abnormal": ["cls": "bad", "cn": "异常"],
            "warning": ["cls": "warn", "cn": "预警"], "risk": ["cls": "warn", "cn": "风险"]
        ]
        let systems: [HealthSystem] = d.details.map { sys in
            let children: [HealthItem] = sys.child.map { it in
                let st = (it.status ?? "").lowercased()
                let m: [String: String]
                if let found = map[st] { m = found }
                else if it.status == nil { m = ["cls": "na", "cn": "未知"] }
                else { m = ["cls": "warn", "cn": it.status ?? ""] }
                let name = it.itemName ?? ""
                return HealthItem(
                    name: name,
                    statusCls: m["cls"] ?? "ok",
                    statusText: m["cn"] ?? "",
                    desc: it.description,
                    detect: it.detectValue,
                    suggest: it.suggest
                )
            }
            let hasBad = children.contains { $0.statusCls == "bad" }
            let hasWarn = children.contains { $0.statusCls == "warn" }
            let allUnknown = !children.isEmpty && children.allSatisfy { $0.statusCls == "na" }
            let sysCls = hasBad ? "bad" : (hasWarn ? "warn" : (allUnknown ? "na" : "ok"))
            let sysText = hasBad ? "故障" : (hasWarn ? "预警" : (allUnknown ? "未知" : "正常"))
            return HealthSystem(
                name: sys.itemName ?? "",
                statusCls: sysCls,
                statusText: sysText,
                children: children,
                open: hasBad
            )
        }
        let timeStr = d.checkTime ?? ""
        let idStr = d.checkHistoryId
        let statusMap: [String: String] = [
            "normal": "正常", "fault": "故障", "warning": "预警",
            "risk": "风险", "abnormal": "异常", "ok": "正常"
        ]
        let vehicleStatus = d.status.flatMap { statusMap[$0] ?? $0 }
        return HealthModel(
            time: timeStr,
            score: score == nil ? "--" : "\(Int(score!.rounded()))",
            scorePct: score == nil ? 0 : max(0, min(100, Int(score!.rounded()))),
            counts: [
                CountPill(key: "正常", n: d.normalCount.map { String($0) } ?? "--", cls: "ok"),
                CountPill(key: "风险", n: d.riskCount.map { String($0) } ?? "--", cls: "warn"),
                CountPill(key: "故障", n: d.faultCount.map { String($0) } ?? "--", cls: "bad")
            ],
            systems: systems,
            id: idStr,
            checkId: d.checkHistoryId,
            endTime: d.carDataUpdateTime,
            vehicleStatus: vehicleStatus
        )
    }
}
