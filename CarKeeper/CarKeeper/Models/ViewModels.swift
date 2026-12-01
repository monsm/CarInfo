import Foundation

// MARK: - Round 2 note
//
// `VM` used to live entirely in this one ~600-line file. It is now split by
// domain into `ViewModels.swift` (this file: the enum declaration plus the
// generic, cross-domain helpers every other file needs) and:
//   - ViewModels+Vehicle.swift  (car picker, vehicle summary, maintenance
//     plan, user profile)
//   - ViewModels+Charge.swift   (charge power, the energy/battery dashboard
//     model)
//   - ViewModels+Control.swift  (body/drive/comfort/tyre status chips,
//     alarm aggregation, report-age formatting)
//   - ViewModels+Location.swift (GPS/location resolution, heading, moving)
//   - ViewModels+Health.swift   (vehicle health-check model)
// This is a pure file-level move: every function kept its exact body, its
// exact external signature, and its `VM.` call sites are unaffected (`VM`
// is still one `enum`, just declared via `extension VM` in five more
// files - standard, zero-risk Swift). See REFACTOR_SUMMARY.md round 2
// section for the before/after file list.
//
// Also see the round 2 note that used to open this file for the separate,
// deeper change this split sits on top of: every function below (and in the
// five extension files) now decodes its `[String: Any?]`/`[String: Any]?`
// cache dictionary into the matching `NetworkContracts.swift` struct up
// front and reads named properties off it, instead of per-call-site
// `ciString`/`ciNumber(dict, ["PascalCaseKey"])` string-key lookups - while
// keeping every external signature identical so no caller anywhere changes.

enum VM {

    static func vnum(_ v: Any?) -> Double? {
        if v == nil { return nil }
        if let s = v as? String, s.isEmpty { return nil }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        return nil
    }
    static func n0(_ v: Any?) -> String? {
        guard let x = vnum(v) else { return nil }
        return String(Int(x.rounded()))
    }
    static func n1(_ v: Any?) -> String? {
        guard let x = vnum(v) else { return nil }
        return String(format: "%.1f", x)
    }
    static func dash(_ v: Any?) -> String? {
        guard let v else { return nil }
        if v is NSNull { return nil }
        if let s = v as? String { return s.isEmpty ? nil : s }
        return "\(v)"
    }
    static func num(_ v: Any?) -> Double {
        vnum(v) ?? 0
    }
    static func s(_ v: Any?, _ dflt: String = "") -> String? {
        guard let v else { return nil }
        if v is NSNull { return nil }
        if let s = v as? String { return s.isEmpty ? nil : s }
        if let n = v as? NSNumber { return n.stringValue }
        return "\(v)"
    }

    static func daysUntil(_ str: Any?) -> Int? {
        guard let t0 = s(str) else { return nil }
        let t = t0.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let d = parseDate(t)
        guard let d else { return nil }
        let diff = Int(ceil((d.timeIntervalSinceNow) / 86400))
        return diff
    }

    static func parseDate(_ t: String) -> Date? {
        let formats = ["yyyy-MM-dd HH:mm:ss", "yyyy/MM/dd HH:mm:ss",
                       "yyyy-MM-dd", "yyyy/M/d", "yyyy.MM.dd", "yyyyMMdd", "yyyy年M月d日"]
        return DateText.shared.date(t, formats: formats, locale: "zh_CN",
                                     timeZone: DateText.serverTimeZone)
    }

    static func serverDate(_ v: Any?) -> Date? {
        guard let t = antiSentinel(v) else { return nil }
        return parseDate(String(t.prefix(19)))
    }

    static func antiSentinel(_ v: Any?) -> String? {
        guard let t = s(v)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        if t.hasPrefix("0000-00-00") { return nil }
        if t.hasPrefix("0001-01-01") { return nil }
        return t
    }

    static func norm360(_ v: Double) -> Double {
        let n = v.truncatingRemainder(dividingBy: 360)
        return n < 0 ? n + 360 : n
    }

    static func directionText(_ angle: Double) -> String {
        let d = ["正北", "东北", "正东", "东南", "正南", "西南", "正西", "西北"]
        let idx = Int((norm360(angle) / 45).rounded()) % 8
        return d[(idx + 8) % 8]
    }

    static func controlOutcome(status: String, handleCode: String) -> Bool? {
        _ = handleCode
        let s = status.lowercased()
        if ["success", "completed", "finish", "finished", "done"].contains(s) { return true }
        if ["runfailure", "failed", "fail", "timeout", "error"].contains(s) { return false }
        return nil
    }

    static func controlOutcomeText(_ outcome: Bool?) -> String {
        switch outcome {
        case true: return "执行成功"
        case false: return "执行失败"
        case nil: return "车端已回执"
        }
    }

    static func nowText() -> String {
        DateText.shared.string(Date(), "yyyy-MM-dd HH:mm:ss")
    }

    struct MaintenancePlan {
        let current: Int
        let last: Int
        let interval: Int
        let fromServer: Bool
        var next: Int { last + interval }
        var remaining: Int { next - current }
    }
}
