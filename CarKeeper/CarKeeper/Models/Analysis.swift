import Foundation

// MARK: - Round 2 note
//
// `AN` used to live entirely in this one ~420-line file, together with the
// free `batteryModel(_:)` function. Both are now split by domain into this
// file (the enum declaration, generic stats helpers, and the `summarize`
// orchestrator) plus:
//   - Analysis+Battery.swift      (battery/charge/power domain verdicts,
//     and `batteryModel(_:)` itself, since the three domains and the model
//     builder are the heaviest, most tightly related block)
//   - Analysis+BodySafety.swift   (body / tyre / safety domain verdicts)
//   - Analysis+Climate.swift      (climate/cabin domain verdict)
//   - Analysis+NetworkService.swift (connectivity + insurance/service
//     due-date domain verdicts)
//
// This is a pure file-level move: every function kept its exact body and
// exact external signature. The one necessary, non-logic change: the nine
// `xxxDomain` functions were `private static func` - Swift's `private`
// is file-scoped, so splitting them into separate `extension AN` files
// while `summarize()` (which calls all nine) stays in this file required
// dropping `private` to the default internal access level. Nothing outside
// this module could see them either way, so this is not an observable
// behavior change - see REFACTOR_SUMMARY.md round 2 section.
//
// Unlike ViewModels.swift, this file's own `cacheObject`/`ciNumber` calls on
// the control/charge dictionaries were deliberately left untouched in this
// pass (not migrated to the `NetworkContracts.swift` typed structs) - see
// that section of REFACTOR_SUMMARY.md for why the type-safety migration was
// scoped to ViewModels.swift only.

enum AN {

    static let BAD = "bad", WARN = "warn", OK = "ok", NA = "na"

    static func stats(_ arr: [Double]) -> (min: Double, max: Double, avg: Double, count: Int)? {
        guard let mn = arr.min(), let mx = arr.max() else { return nil }
        let avg = arr.reduce(0, +) / Double(arr.count)
        return (mn, mx, avg, arr.count)
    }

    static func numberList(_ dict: [String: Any]?, _ key: String) -> [Double] {
        (ciPick(dict, [key]) as? [Any])?.compactMap { (v) -> Double? in
            if let s = v as? String { return Double(s) }
            if let n = v as? NSNumber { return n.doubleValue }
            return nil
        } ?? []
    }

    static func extremeText(_ arr: [Double], digits: Int, lowest: Bool) -> String {
        let v = lowest ? arr.min() : arr.max()
        return v.map { String(format: "%.\(digits)f", $0) } ?? "--"
    }

    static func triState(_ value: Double?, on: String, off: String) -> String {
        guard let value else { return "--" }
        return value == 0 ? on : off
    }

    static func triStateBool(_ value: Double?, on: String, off: String) -> String {
        guard let value else { return "--" }
        return value == 1 ? on : off
    }

    static func barsOf(_ arr: [Double], maxBars: Int = 128) -> [Double] {
        let step = max(1, Int(ceil(Double(arr.count) / Double(maxBars))))
        var out: [Double] = []
        var i = 0
        while i < arr.count { out.append(arr[i]); i += step }
        return out
    }

    static func summarize(_ cache: [String: Any?], _ carRaw: [String: Any]?) -> Summary {
        let hasCtrl = cacheObject(cache, "control") != nil
        let control = cacheObject(cache, "control")
        var domains: [DomainVerdict] = []

        domains.append(AN.batteryDomain(cache))
        domains.append(AN.chargeDomain(cache))
        domains.append(AN.bodyDomain(cache))
        domains.append(AN.tyreDomain(cache))
        domains.append(AN.climateDomain(cache))
        domains.append(AN.powerDomain(cache))
        domains.append(AN.safetyDomain(cache, control: control, hasCtrl: hasCtrl))
        domains.append(AN.networkDomain(cache))
        domains.append(AN.serviceDomain(cache, carRaw))

        let badN = domains.filter { $0.cls == BAD }.count
        let warnN = domains.filter { $0.cls == WARN }.count
        let overall: OverallVerdict
        if !hasCtrl {
            overall = OverallVerdict(cls: NA, title: "等待车辆数据", sub: "下拉刷新获取最新车况")
        } else if badN == 0 && warnN == 0 {
            let done = domains.filter { $0.cls != NA }.count
            overall = OverallVerdict(cls: OK, title: "一切正常", sub: "\(done) 个系统检查完毕")
        } else {
            let c: String = badN > 0 ? BAD : WARN
            overall = OverallVerdict(cls: c, title: "\(badN + warnN) 项需要注意",
                                     sub: "异常 \(badN) 项 · 关注 \(warnN) 项")
        }
        return Summary(overall: overall, domains: domains.filter { $0.key != "never" })
    }
}
